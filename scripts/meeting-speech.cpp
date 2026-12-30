// Synchronous, single-owner bridge. Swift serializes the two channels away from the audio callbacks.
// The app loads this library from its signed Frameworks directory. It never loads code from a model folder.
#include <nemo_speech/asr.h>
#include <nemo_speech/diar.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <deque>
#include <memory>
#include <string>
#include <utility>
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
constexpr int previewQuiet = 4 * frame;  // one 80 ms encoder frame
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
    static constexpr double minimumRMS = .00175;
    std::array<double, 3> minima = {1, 1, 1};
    double idle = .00035;

    constexpr bool voiced(double rms, int64_t frameIndex, bool inPhrase) {
        auto &minimum = minima[(frameIndex / framesPerSecond) % minima.size()];
        minimum = frameIndex % framesPerSecond == 0 ? rms : std::min(minimum, rms);

        const double base = std::max(minimumRMS, idle * 3.5);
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

// Keep the cap independent of the acoustics. Report speech resuming after
// a cut even if the next stream hasn't decoded a word yet.
enum Signal { none, draftText, segment, continuation, quietAfterCut, previewText, previewFailed };
constexpr Signal activity(bool speaking, int64_t quiet) {
    return speaking ? continuation : quiet >= trailingQuiet ? quietAfterCut : none;
}

constexpr bool forced(size_t samples, int64_t quiet) {
    return samples >= utteranceLimit && quiet < trailingQuiet;
}

static_assert(!forced(utteranceLimit - frame, 0) && forced(utteranceLimit, 0)
    && forced(utteranceLimit, trailingQuiet - frame) && !forced(utteranceLimit, trailingQuiet)
    && activity(false, trailingQuiet - frame) == none && activity(false, trailingQuiet) == quietAfterCut
    && activity(true, 0) == continuation, "A cut must not end speech or lose the following quiet.");

struct Track {
    std::vector<float> samples;
    std::string draft, output;
    int64_t received = 0, lastVoice = 0;
    InputFloor floor;
    int active = 0;
    bool afterCut = false, previewing = false;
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
        previewing = false;
    }
};

// Both a label and a handoff require this much speech from a voice.
constexpr int voiceEvidence = rate / 10;

// A second voice can first appear for less than one evidence window,
// then hesitate. Keep those frames out of the first decoder while the
// diarizer resolves them. An earlier pause inside the first speaker's
// last word is not a handoff if their own frames follow that pause.
struct VoiceTransition {
    int64_t previousEnd = 0;
    int64_t at = -1;
    bool confirmed = false;

    constexpr bool beforeLastWord(int64_t sample) const { return sample < previousEnd && sample < at; }
    constexpr bool reached(int64_t sample) const { return at >= 0 && sample >= at; }
};

constexpr VoiceTransition transition(int64_t end, int64_t start, int64_t evidence) {
    // At a handoff both probabilities can be high for a single voice
    // evidence window. Longer simultaneous activity has no safe split.
    if (end - start > voiceEvidence) return {};
    return {end, ((end + start + frame) / (2 * frame)) * frame, evidence >= voiceEvidence};
}

static_assert([] {
    // Eight 10 ms frames of A after 20 ms quiet, then a 120 ms gap.
    const auto trailing = transition(1'600, 3'520, 1'600);
    // B touches A, begins with 80 ms, then continues after hesitating.
    const auto shortOnset = transition(1'600, 1'600, 1'280);
    const auto confirmed = transition(1'600, 1'600, 1'600);
    return trailing.beforeLastWord(320) && !trailing.reached(1'600)
        && shortOnset.reached(1'600) && !shortOnset.confirmed
        && confirmed.reached(1'600) && confirmed.confirmed
        && transition(3'200, 1'600, 1'600).at == 8 * frame
        && !transition(3'360, 1'600, 1'600).reached(6'400);
}());

double rms(const float *input) {
    double energy = 0;
    for (int i = 0; i < frame; ++i) energy += input[i] * input[i];
    return std::sqrt(energy / frame);
}

// A forced cut can divide one stretch of simultaneous speech into two
// pieces too short to identify independently. Keep both sides uncertain.
template <class Mixed>
constexpr bool crossesCut(int64_t cut, int64_t first, int64_t stop, int64_t step, Mixed mixed) {
    // Count evidence like label() does. A dip in either prediction at
    // the cut needn't erase the surrounding overlap. Neither side can
    // reach the threshold by itself.
    const auto radius = voiceEvidence / step;
    int64_t overlap = 0;
    for (auto i = std::max(first, cut - radius); i < std::min(stop, cut + radius); ++i) {
        if (mixed(i)) overlap += step;
    }
    return overlap > voiceEvidence;
}

static_assert([] {
    const auto eitherSide = [](int64_t i) { return i >= 14 && i < 26; };
    return crossesCut(20, 0, 30, 160, eitherSide) && !crossesCut(26, 0, 30, 160, eitherSide)
        && crossesCut(20, 0, 30, 160, [&](int64_t i) { return i != 20 && eitherSide(i); })
        && crossesCut(20, 0, 30, 160, [&](int64_t i) { return i != 19 && eitherSide(i); })
        && !crossesCut(20, 20, 30, 160, [](int64_t) { return true; })
        && !crossesCut(20, 0, 30, 160, [](int64_t i) { return i >= 15 && i < 25; });
}());

struct Engine {
    Model *draft = nullptr, *finalizer = nullptr;
    nemo_speech_diar_model *diar = nullptr;
    nemo_speech_diar_stream *voices = nullptr;
    int64_t speakerStep = 0;
    Track tracks[2];
    std::vector<float> probabilities;
    int64_t base = 0, count = 0;
    std::deque<std::array<float, frame>> roomAudio;
    int64_t lastSound = 0;
    int64_t mixedCut = -1;
    bool sharedMic = false;
    bool finishedVoices = false;

    ~Engine() {
        for (auto &track: tracks) track.reset();
        if (voices) nemo_speech_diar_stream_close(voices);
        if (diar) nemo_speech_diar_destroy(diar);
        if (draft) nemo_speech_asr_destroy(draft);
        if (finalizer) nemo_speech_asr_destroy(finalizer);
    }

    void open(const char *first, const char *second, const char *speaker, bool room) {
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
        // Only a shared mic needs speaker evidence before recognition.
        // Process each encoder frame there. Keep the usual batch on calls.
        sharedMic = room;
        options.chunk_frames = sharedMic ? 1 : 3;
        options.right_context_frames = 1;
        options.fifo_frames = 264;
        options.spkcache_frames = 264;
        options.update_period_frames = 222;
        check(nemo_speech_diar_create(&options, &diar));
        // Compare whole samples on the audio clock. The model reports
        // 10 ms as 0.0099999998 s. Ten frames must count as 100 ms,
        // and rounding each timestamp separately would drift on long calls.
        speakerStep = std::llround(nemo_speech_diar_seconds_per_frame(diar) * rate);
        if (speakerStep <= 0) throw -1;
        check(nemo_speech_diar_stream_open(diar, &voices));
    }

    // Only inspect frames for this utterance, even after automatic stream compaction.
    // Treat competing speakers as uncertain instead of attributing a merged question to one person.
    int label(int64_t start, int64_t end, bool shared, VoiceTransition *boundary = nullptr) {
        const int speakers = nemo_speech_diar_num_speakers(diar);
        const auto available = nemo_speech_diar_frame_count(voices);
        const auto first = nemo_speech_diar_frame_probs_start(voices);
        if (available <= first || speakers < 1 || speakers > 8) return 0;
        // Several drafts or candidate handoffs can use the same inference.
        if (count != available || base != first) {
            probabilities.resize((available - first) * speakers);
            check(nemo_speech_diar_frame_probs(voices, probabilities.data(), probabilities.size()));
            count = available;
            base = first;
        }
        std::array<int, 8> amounts{};
        std::array<int64_t, 8> begins{}, ends{};
        int overlap = 0;
        const int64_t begin = std::max(base, start / speakerStep);
        const int64_t stop = std::min(count, end / speakerStep);
        for (auto i = begin; i < stop; ++i) {
            int active = 0;
            for (int s = 0; s < speakers; ++s) {
                if (probabilities[(i - base) * speakers + s] < .5f) continue;
                if (!amounts[s]) begins[s] = i;
                ends[s] = i + 1;
                ++amounts[s];
                ++active;
            }
            if (active > 1) ++overlap;
        }
        const auto winner = std::max_element(amounts.begin(), amounts.end());
        if (*winner * speakerStep < voiceEvidence) return 0;
        // Looking for a cut before recognition is distinct from giving
        // a name to recorded speech. Keep the latter conservative.
        const auto mixed = overlap * speakerStep;
        if (boundary ? mixed > voiceEvidence : mixed >= previewQuiet) return -1;
        const int speaker = winner - amounts.begin();
        const double threshold = std::max(.16 * rate, *winner * speakerStep * .22);
        *winner = 0;
        const auto other = std::max_element(amounts.begin(), amounts.end());
        if (!shared) return *other * speakerStep >= threshold ? -1 : speaker + 1;
        // Two sustained voices on one microphone never inherit one name.
        // Split only a sequential pair with distinct beginnings and endings.
        const auto secondary = *other * speakerStep;
        if (boundary && secondary > 0) {
            int a = speaker, b = other - amounts.begin();
            if (begins[a] > begins[b]) std::swap(a, b);
            if (begins[a] < begins[b] && ends[b] > ends[a] && (a == speaker || secondary >= voiceEvidence)) {
                *boundary = transition(ends[a] * speakerStep, begins[b] * speakerStep, secondary);
            }
        }
        return secondary >= voiceEvidence ? -1 : speaker + 1;
    }

    // Use the same attribution for the transcript and the next handoff.
    // A short continuation can sound clear in isolation even though
    // simultaneous voices straddled the previous recognition limit.
    int recordedSpeaker(int64_t start, int64_t end, bool shared) {
        const int id = label(start, end, shared);
        return shared && start == mixedCut ? -1 : id;
    }

    std::string recognize(const Track &t, nemo_speech_asr_recognition_options options) {
        options.interim_results = false;
        options.enable_word_time_offsets = true;
        Result *raw = nullptr;
        const auto status = nemo_speech_asr_recognize_f32(finalizer, &options, t.samples.data(), t.samples.size(), rate, &raw);
        std::unique_ptr<Result, decltype(&nemo_speech_asr_result_destroy)> result(raw, nemo_speech_asr_result_destroy);
        check(status);
        const char *full = raw ? nemo_speech_asr_result_transcript(raw, 0) : nullptr;
        return full && *full ? formatted(raw, full) : "";
    }

    const char *push(int index, const float *input, int64_t *stats, bool allowPreview) {
        if (sharedMic && index != 0) throw -1;
        if ((sharedMic || index == 1) && voices) {
            const auto before = Clock::now();
            if (input) check(nemo_speech_diar_stream_push_f32(voices, input, frame, rate));
            else if (!finishedVoices) {
                check(nemo_speech_diar_stream_finish(voices));
                finishedVoices = true;
            }
            stats[6] = elapsedUS(before);
            if (sharedMic) return room(input, stats, allowPreview);
        }
        return transcribe(index, input, stats, allowPreview);
    }

    enum class AfterGap { proceed, wait, separate };

    // Check each side of a real pause independently. A very short first
    // syllable may have audio but no speaker prediction yet. Keep that
    // syllable with the incoming voice. If people talked over each other
    // before this pause, their mixed label must not hide a new, clear turn.
    AfterGap afterGap(const Track &t, int64_t through, bool draining) {
        // Even one quiet input frame can separate two people. Requiring
        // a whole encoder frame here would release the next syllable
        // before its voice has enough evidence to be identified.
        if (!t.stream || t.received == t.lastVoice) return AfterGap::proceed;
        auto floor = t.floor;
        if (!floor.voiced(rms(roomAudio.front().data()), t.received / frame, true)) return AfterGap::proceed;
        const int next = label(t.received, through, true);
        if (next == 0 && !draining && roomAudio.size() * frame < trailingQuiet) return AfterGap::wait;
        if (next <= 0) return AfterGap::proceed;
        const int prior = recordedSpeaker(t.received - static_cast<int64_t>(t.samples.size()), t.lastVoice, true);
        if (prior < 0 && t.received - t.lastVoice < previewQuiet) return AfterGap::proceed;
        return prior != 0 && prior != next ? AfterGap::separate : AfterGap::proceed;
    }

    // Speaker inference produces batches. On one shared mic, keep the
    // unclassified tail and one voice's worth of evidence ahead of ASR.
    // A fast reply then starts its own stream before a draft, preview or
    // 24-second cut could attach it to the first speaker. No audio is replayed.
    const char *room(const float *input, int64_t *stats, bool allowPreview) {
        auto &t = tracks[0];
        if (input) {
            if (roomAudio.size() * frame >= utteranceLimit) throw -1;
            std::copy_n(input, frame, roomAudio.emplace_back().begin());
            if (rms(input) > InputFloor::minimumRMS) lastSound = t.received + roomAudio.size() * frame;
        }
        const auto through = nemo_speech_diar_frame_count(voices) * speakerStep;
        // Once labels cover all possible speech, the remaining input is
        // below even the lowest speech floor. Pass that quiet through now
        // so confirmation and preview do not wait an extra inference batch.
        const auto ready = through >= lastSound ? t.received + static_cast<int64_t>(roomAudio.size()) * frame : through - voiceEvidence;
        VoiceTransition boundary;
        bool checked = false;
        while (!roomAudio.empty() && (!input || t.received + frame <= ready)) {
            // Draining can open a stream mid-loop and has no later input
            // callback to notice a change of voice in that last batch.
            if (t.stream && !checked) {
                const auto before = Clock::now();
                label(t.received - static_cast<int64_t>(t.samples.size()), through, true, &boundary);
                stats[6] += elapsedUS(before);
                checked = true;
            }
            const bool reached = boundary.reached(t.received);
            if (reached && !boundary.confirmed && input && roomAudio.size() * frame < trailingQuiet) break;
            const auto gap = boundary.beforeLastWord(t.received) ? AfterGap::proceed : afterGap(t, through, !input);
            if (gap == AfterGap::wait) break;
            const bool handoff = gap == AfterGap::separate || (reached && boundary.confirmed);
            const auto text = transcribe(0, handoff ? nullptr : roomAudio.front().data(), stats, input && allowPreview);
            if (!handoff) roomAudio.pop_front();
            if (stats[0] == segment || (input && stats[0] != none)) {
                // The queued tail can already contain another voice. It
                // shifts the audio timestamp but is not observed silence.
                stats[8] = roomAudio.size() * frame;
                return text;
            }
            // During drain only completed speech is delivered.
            std::fill_n(stats, 6, 0);
        }
        return input ? nullptr : transcribe(0, nullptr, stats, false);
    }

    const char *transcribe(int index, const float *input, int64_t *stats, bool allowPreview) {
        auto &t = tracks[index];
        const bool flush = !input;
        auto options = nemo_speech_asr_recognition_options_default();
        options.language_code = "en-US";
        options.enable_automatic_punctuation = true;
        if (input) {
            t.received += frame;
            const bool voiced = t.floor.voiced(rms(input), t.received / frame - 1, t.stream != nullptr);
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
                // Mark a possible handoff before recognition yields words.
                // Only a confirmed turn can dismiss an answer.
                stats[0] = continuation;
            }
            // Tell the consumer about real activity before waiting for the first
            // decoded word of the next pass. Keep these signals out of the transcript.
            if (t.afterCut) {
                stats[0] = activity(t.stream != nullptr, t.received - t.lastVoice);
                t.afterCut = stats[0] == none;
            }
            if (!t.stream) return nullptr;
            check(nemo_speech_asr_stream_push_f32(t.stream, t.samples.data() + t.samples.size() - size, size, rate));
            t.collect();
        }
        if (!t.stream) return nullptr;
        stats[1] = t.received - static_cast<int64_t>(t.samples.size());
        stats[2] = t.received - t.lastVoice;
        // Share the same speaker evidence on stable drafts, previews and
        // finals. Two voices can be evident long before either pauses.
        const auto identify = [&] {
            if (!voices || (index == 0 && !sharedMic)) return;
            const auto before = Clock::now();
            int speaker = recordedSpeaker(stats[1], t.lastVoice, sharedMic);
            if (sharedMic && forced(t.samples.size(), stats[2])) {
                const auto n = nemo_speech_diar_num_speakers(diar);
                if (n >= 2 && n <= 8 && crossesCut(t.received / speakerStep, base, count, speakerStep, [&](int64_t i) {
                    const auto row = probabilities.data() + (i - base) * n;
                    return std::count_if(row, row + n, [](float p) { return p >= .5f; }) > 1;
                })) {
                    mixedCut = t.received;
                    speaker = -1;
                }
            }
            stats[3] = std::max(0, speaker);
            stats[4] = speaker < 0;
            stats[6] += elapsedUS(before);
        };
        if (!flush && t.samples.size() < utteranceLimit && stats[2] < trailingQuiet) {
            // After one 80 ms encoder frame of quiet, get a provisional
            // full-context reading. Keep the stream open and let the final
            // pass revise it. Skip this extra work if capture is behind.
            if (allowPreview && stats[2] == previewQuiet && !t.draft.empty()) {
                const auto before = Clock::now();
                try {
                    auto text = recognize(t, options);
                    if (!text.empty()) {
                        stats[5] = elapsedUS(before);
                        identify();
                        stats[0] = previewText;
                        t.previewing = true;
                        t.output = std::move(text);
                        return t.output.c_str();
                    }
                } catch (int code) {
                    stats[0] = previewFailed;
                    stats[5] = code;
                    return nullptr;
                }
            }
            if (stats[2] == 0) t.previewing = false;
            if (t.previewing || t.draft.empty() || t.draft == t.output) return nullptr;
            identify();
            stats[0] = draftText;
            t.output = t.draft;
            return t.output.c_str();
        }
        const auto start = Clock::now();
        check(nemo_speech_asr_stream_finish(t.stream));
        t.collect();
        t.output = recognize(t, options);
        stats[5] = elapsedUS(start);
        identify();
        stats[0] = segment;
        stats[7] = t.output.empty() ? 2 : forced(t.samples.size(), stats[2]);
        if (t.output.empty()) t.output = t.draft;
        t.afterCut = stats[7] == 1;
        t.reset();
        return t.output.c_str();
    }
};
} // namespace

#define TOOLBOX_API extern "C" __attribute__((visibility("default")))

TOOLBOX_API void *meeting_open_v2(const char *first, const char *second, const char *diar, int32_t sharedMic, int32_t *status) noexcept {
    try {
        auto engine = std::make_unique<Engine>();
        engine->open(first, second, diar, sharedMic != 0);
        return engine.release();
    } catch (int code) { *status = code; } catch (...) { *status = -1; }
    return nullptr;
}

// One 320-sample, 16 kHz mono frame. Use 0 (mic) and/or 1 (call). Shared mode accepts only 0.
// Pass null until no text remains to drain a shared mic. Output lives until its next call.
// Kinds: 1 draft, 2 segment, 3 speech onset or continuation, 4 quiet after cut, 5 draft during quiet, 6 preview failure (ASR status in stats[5]).
// stats contains kind, start sample, quiet samples, speaker, overlap, ASR us, diarization us, forced cut, buffered samples.
TOOLBOX_API const char *meeting_push_v2(void *context, int32_t index, const float *frameData, int64_t *stats, int32_t allowPreview) noexcept {
    std::fill_n(stats, 9, 0);
    if (!context || index < 0 || index > 1) { stats[0] = -1; return nullptr; }
    try { return static_cast<Engine *>(context)->push(index, frameData, stats, allowPreview != 0); }
    catch (int code) { stats[0] = -std::abs(code); } catch (...) { stats[0] = -1; }
    return nullptr;
}

TOOLBOX_API void meeting_close(void *context) noexcept { delete static_cast<Engine *>(context); }
