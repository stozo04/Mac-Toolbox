// Synchronous, single-owner bridge. Swift serializes the two channels away from the audio callbacks.
// The app loads this library from its signed Frameworks directory. It never loads code from a model folder.
#include <nemo_speech/asr.h>
#include <nemo_speech/diar.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace {
using Clock = std::chrono::steady_clock;
using Model = nemo_speech_asr_recognizer;
using Stream = nemo_speech_asr_stream;
using Result = nemo_speech_asr_result;
constexpr int rate = 16000;
constexpr int frame = 320;               // 20 ms
// Keep soft leading syllables and allow a short thinking pause without splitting the sentence.
// Provisional words continue to stream throughout the pause. The cap bounds the final pass.
constexpr int preRoll = 4160;            // 260 ms, including the two voiced frames
constexpr int trailingQuiet = 9600;      // 600 ms
constexpr int utteranceLimit = 24 * rate;

int64_t elapsedUS(Clock::time_point start) {
    return std::chrono::duration_cast<std::chrono::microseconds>(Clock::now() - start).count();
}

void check(nemo_speech_asr_status status) {
    if (status) throw static_cast<int>(status);
}

void createModel(const char *path, bool streaming, Model **out) {
    nemo_speech_asr_backend_config backend{};
    backend.size = sizeof(backend);
    backend.gpu = 0;
    nemo_speech_asr_model_config model{};
    model.size = sizeof(model);
    model.path = path;
    // One right-context frame gives the streaming model a 160 ms step. The
    // independent full-context decoder still owns every saved word.
    nemo_speech_asr_streaming_config chunk{sizeof(chunk), .16f, 1.92f, 1.92f, 1};
    nemo_speech_asr_recognizer_config config{};
    config.size = sizeof(config);
    config.backend = &backend;
    config.model = &model;
    if (streaming) config.streaming = &chunk;
    check(nemo_speech_asr_create(&config, out));
}

// Preserve spacing before terms such as .NET when the runtime joins punctuation to the preceding word.
// Use word boundaries only when the recognizer provides the exact same text, apart from spaces.
std::string formatted(Result *result, const std::string &text) {
    std::string joined;
    const auto count = nemo_speech_asr_result_word_count(result, 0);
    for (size_t i = 0; i < count; ++i) {
        const auto word = nemo_speech_asr_result_word_text(result, 0, i);
        if (!word || !*word) continue;
        if (!joined.empty()) joined += " ";
        joined += word;
    }
    auto compact = [](std::string s) {
        s.erase(std::remove(s.begin(), s.end(), ' '), s.end());
        return s;
    };
    return joined.size() > text.size() && compact(joined) == compact(text) ? joined : text;
}

// Two loud frames at startup can open a stream before the normal noise estimate has
// a chance to settle. Track the quietest frame of the last two seconds plus this
// second even while transcribing. Each input learns independently. A drop in room
// noise takes effect immediately, and the cap protects speech in louder rooms.
struct InputFloor {
    static constexpr int framesPerSecond = rate / frame;
    std::array<double, 3> minima = {1, 1, 1};
    double idle = .00035;

    constexpr bool voiced(double rms, int64_t frameIndex, bool inPhrase) {
        auto &minimum = minima[(frameIndex / framesPerSecond) % minima.size()];
        minimum = frameIndex % framesPerSecond == 0 ? rms : std::min(minimum, rms);

        const double base = std::max(.00175, idle * 3.5);
        if (!inPhrase && rms <= base) idle = .95 * idle + .05 * std::min(.015, rms);

        // Ignore the moving floor until we have a full second of samples.
        if (frameIndex + 1 < framesPerSecond) return rms > base;
        const double steady = std::min(.006, *std::min_element(minima.begin(), minima.end()));
        return rms > std::max(base, steady * 3.5);
    }
};

// Check both the stuck-open case and the return to a quiet room at bridge build time.
static_assert([] {
    InputFloor input;
    constexpr int second = InputFloor::framesPerSecond;
    if (!input.voiced(.003, 0, false)) return false;
    for (int i = 1; i < 4 * second; ++i) {
        if (input.voiced(.003, i, true) && i >= second) return false;
    }
    return input.voiced(.025, 4 * second, false)
        && !input.voiced(.0002, 4 * second + 1, true)
        && input.voiced(.002, 4 * second + 2, false);
}(), "Steady background must not hold a phrase open or mask later quiet speech.");

struct Track {
    std::vector<float> samples;
    std::string draft, output;
    int64_t received = 0, lastVoice = 0;
    InputFloor floor;
    int active = 0;
    bool afterCut = false;
    Stream *stream = nullptr;

    void collect() {
        while (true) {
            Result *raw = nullptr;
            check(nemo_speech_asr_stream_next(stream, &raw));
            if (!raw) break;
            std::unique_ptr<Result, decltype(&nemo_speech_asr_result_destroy)> item(raw, nemo_speech_asr_result_destroy);
            if (const char *text = nemo_speech_asr_result_transcript(raw, 0)) draft = text;
        }
    }

    void reset() {
        if (stream) nemo_speech_asr_stream_close(stream);
        stream = nullptr;
        samples.clear();
        draft.clear();
        active = 0;
    }
};

struct Engine {
    Model *draft = nullptr, *finalizer = nullptr;
    nemo_speech_diar_model *diar = nullptr;
    nemo_speech_diar_stream *voices = nullptr;
    Track tracks[2];

    ~Engine() {
        for (auto &track: tracks) track.reset();
        if (voices) nemo_speech_diar_stream_close(voices);
        if (diar) nemo_speech_diar_destroy(diar);
        if (draft) nemo_speech_asr_destroy(draft);
        if (finalizer) nemo_speech_asr_destroy(finalizer);
    }

    void open(const char *first, const char *second, const char *speaker) {
        createModel(first, true, &draft);
        createModel(second, false, &finalizer);
        // Force the first Metal graph and decoder setup before audio capture. This throwaway
        // inference uses silence and never advances a meeting's clock or speaker history.
        std::vector<float> silence(rate, 0.0f);
        auto recognition = nemo_speech_asr_recognition_options_default();
        recognition.language_code = "en-US";
        Result *result = nullptr;
        const auto status = nemo_speech_asr_recognize_f32(finalizer, &recognition, silence.data(), silence.size(), rate, &result);
        if (result) nemo_speech_asr_result_destroy(result);
        check(status);
        if (!speaker) return;
        nemo_speech_diar_model_config options{};
        options.size = sizeof(options);
        options.model_path = speaker;
        options.gpu = 0;
        options.left_context_frames = -1;
        options.chunk_frames = 3;
        options.right_context_frames = 1;
        options.fifo_frames = 264;
        options.spkcache_frames = 264;
        options.update_period_frames = 222;
        check(nemo_speech_diar_create(&options, &diar));
        check(nemo_speech_diar_stream_open(diar, &voices));
    }

    // Only inspect frames for this utterance, even after automatic stream compaction.
    // Treat competing speakers as uncertain instead of attributing a merged question to one person.
    void label(double start, double end, int64_t *stats) {
        const auto base = nemo_speech_diar_frame_probs_start(voices);
        const auto count = nemo_speech_diar_frame_count(voices);
        const int speakers = nemo_speech_diar_num_speakers(diar);
        const double step = nemo_speech_diar_seconds_per_frame(diar);
        if (count <= base || step <= 0 || speakers < 1 || speakers > 8) return;
        std::vector<float> frames((count - base) * speakers);
        check(nemo_speech_diar_frame_probs(voices, frames.data(), frames.size()));
        std::array<int, 8> amounts{};
        int overlap = 0;
        const int64_t begin = std::max(base, static_cast<int64_t>(start / step));
        const int64_t stop = std::min(count, static_cast<int64_t>(end / step));
        for (auto i = begin; i < stop; ++i) {
            int active = 0;
            for (int s = 0; s < speakers; ++s) {
                if (frames[(i - base) * speakers + s] >= .5f) { ++amounts[s]; ++active; }
            }
            if (active > 1) ++overlap;
        }
        const auto winner = std::max_element(amounts.begin(), amounts.end());
        if (*winner * step < .10) return;
        stats[3] = 1 + (winner - amounts.begin());
        const double threshold = std::max(.16, *winner * step * .22);
        *winner = 0;
        if (overlap * step >= .08 || *std::max_element(amounts.begin(), amounts.end()) * step >= threshold) {
            stats[4] = 1;
            stats[3] = 0;
        }
    }

    const char *push(int index, const float *input, int64_t *stats) {
        auto &t = tracks[index];
        const bool flush = !input;
        if (index == 1 && voices) {
            const auto before = Clock::now();
            if (flush) check(nemo_speech_diar_stream_finish(voices));
            else check(nemo_speech_diar_stream_push_f32(voices, input, frame, rate));
            stats[6] = elapsedUS(before);
        }
        auto options = nemo_speech_asr_recognition_options_default();
        options.language_code = "en-US";
        options.enable_automatic_punctuation = true;
        if (input) {
            t.received += frame;
            double energy = 0;
            for (int i = 0; i < frame; ++i) energy += input[i] * input[i];
            double rms = std::sqrt(energy / frame);
            const bool voiced = t.floor.voiced(rms, t.received / frame - 1, t.stream != nullptr);
            if (voiced) t.lastVoice = t.received;
            t.active = voiced ? t.active + 1 : 0;
            if (!t.stream && t.samples.size() >= preRoll) t.samples.erase(t.samples.begin(), t.samples.begin() + frame);
            t.samples.insert(t.samples.end(), input, input + frame);
            size_t size = frame;
            if (!t.stream && t.active >= 2) {
                options.interim_results = true;
                check(nemo_speech_asr_streaming_recognize(draft, &options, &t.stream));
                size = t.samples.size();
                t.output.clear();
            }
            // Tell the consumer about real activity before waiting for the first
            // decoded word of the next pass. Keep these signals out of the transcript.
            if (t.afterCut && (t.stream || t.received - t.lastVoice >= trailingQuiet)) {
                stats[0] = t.stream ? 3 : 4;
                t.afterCut = false;
            }
            if (!t.stream) return nullptr;
            check(nemo_speech_asr_stream_push_f32(t.stream, t.samples.data() + t.samples.size() - size, size, rate));
            t.collect();
        }
        if (!t.stream) return nullptr;
        stats[1] = t.received - static_cast<int64_t>(t.samples.size());
        stats[2] = t.received - t.lastVoice;
        if (!flush && t.samples.size() < utteranceLimit && stats[2] < trailingQuiet) {
            // After two decoder steps without voice, pass the entire current
            // hypothesis for early reasoning. Do not end or split the turn.
            const bool preview = stats[2] == 16 * frame;
            if (t.draft.empty() || (!preview && t.draft == t.output)) return nullptr;
            if (preview && index == 1 && voices) label(stats[1] / double(rate), t.lastVoice / double(rate), stats);
            stats[0] = preview ? 5 : 1;
            t.output = t.draft;
            return t.output.c_str();
        }
        const auto start = Clock::now();
        check(nemo_speech_asr_stream_finish(t.stream));
        t.collect();
        options.interim_results = false;
        options.enable_word_time_offsets = true;
        Result *raw = nullptr;
        check(nemo_speech_asr_recognize_f32(finalizer, &options, t.samples.data(), t.samples.size(), rate, &raw));
        std::unique_ptr<Result, decltype(&nemo_speech_asr_result_destroy)> result(raw, nemo_speech_asr_result_destroy);
        const char *full = raw ? nemo_speech_asr_result_transcript(raw, 0) : nullptr;
        t.output = full && *full ? formatted(raw, full) : t.draft;
        stats[5] = elapsedUS(start);
        if (index == 1 && voices) {
            const auto before = Clock::now();
            label(stats[1] / double(rate), t.lastVoice / double(rate), stats);
            stats[6] += elapsedUS(before);
        }
        stats[0] = 2;
        stats[7] = !full || !*full ? 2 : (t.samples.size() >= utteranceLimit ? 1 : 0);
        t.afterCut = stats[7] == 1 && stats[2] < trailingQuiet;
        t.reset();
        return t.output.c_str();
    }
};
} // namespace

#define TOOLBOX_API extern "C" __attribute__((visibility("default")))

TOOLBOX_API void *meeting_open(const char *first, const char *second, const char *diar, int32_t *status) noexcept {
    try {
        auto engine = std::make_unique<Engine>();
        engine->open(first, second, diar);
        return engine.release();
    } catch (int code) { *status = code; } catch (...) { *status = -1; }
    return nullptr;
}

// One 320-sample, 16 kHz mono frame. A null input drains that track. Output lives until its next call.
// Kinds: 1 draft, 2 segment, 3 continuation, 4 quiet after cut, 5 draft during quiet.
// stats contains kind, start sample, trailing samples, speaker, overlap, ASR us, diarization us, forced cut.
TOOLBOX_API const char *meeting_push(void *context, int32_t index, const float *frameData, int64_t *stats) noexcept {
    std::fill_n(stats, 8, 0);
    if (!context || index < 0 || index > 1) { stats[0] = -1; return nullptr; }
    try { return static_cast<Engine *>(context)->push(index, frameData, stats); }
    catch (int code) { stats[0] = -std::abs(code); } catch (...) { stats[0] = -1; }
    return nullptr;
}

TOOLBOX_API void meeting_close(void *context) noexcept { delete static_cast<Engine *>(context); }
