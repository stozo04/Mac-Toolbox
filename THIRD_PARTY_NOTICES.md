# Third-party software in Toolbox

Toolbox ships these programs inside the app (Contents/Resources) and runs them as separate processes, and compiles the
libraries further down into the app itself.

## Sparkle

Toolbox uses [Sparkle](https://github.com/sparkle-project/Sparkle) for app updates.
See `Contents/Resources/Licenses/Sparkle.txt` in Toolbox.app for its license and bundled notices.

## yt-dlp
Public domain (The Unlicense). https://github.com/yt-dlp/yt-dlp
The standalone macOS build bundles Python (PSF License) and other libraries; see the yt-dlp
repository for their licenses.

## FFmpeg (ffmpeg, ffprobe)
Licensed under the GNU Lesser General Public License, version 2.1 or later. https://ffmpeg.org
Toolbox's copy is built from the unmodified FFmpeg source with `--disable-gpl --disable-nonfree`
and no external codec libraries, using `scripts/fetch-tools.sh` in the Toolbox repository.
The exact source tarball is https://ffmpeg.org/releases/ (version named in that script).
You may rebuild and replace these programs: run `scripts/fetch-tools.sh` and copy the results over
`Toolbox.app/Contents/Resources/ffmpeg` and `ffprobe`.

## libwebp (WebP encoder)
Compiled into the Toolbox app itself (not a separate program) so it can save WebP images. Version 1.6.0,
unmodified source in `Sources/CWebP/`. https://chromium.googlesource.com/webm/libwebp
BSD 3-Clause license:

    Copyright (c) 2010, Google Inc. All rights reserved.

    Redistribution and use in source and binary forms, with or without
    modification, are permitted provided that the following conditions are
    met:

      * Redistributions of source code must retain the above copyright
        notice, this list of conditions and the following disclaimer.

      * Redistributions in binary form must reproduce the above copyright
        notice, this list of conditions and the following disclaimer in
        the documentation and/or other materials provided with the
        distribution.

      * Neither the name of Google nor the names of its contributors may
        be used to endorse or promote products derived from this software
        without specific prior written permission.

    THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
    "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
    LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
    A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
    HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
    SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
    LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
    DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
    THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
    (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
    OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

Toolbox is not affiliated with the FFmpeg, yt-dlp or WebP projects.

## llama.cpp
Compiled into the Toolbox app itself; it runs the Vault's smart search model. Build tag b11461 with one small patch
(`scripts/llama.cpp-no-logits.patch`), built by `scripts/build-llama.sh`. https://github.com/ggml-org/llama.cpp
MIT License, Copyright (c) 2023-2026 The ggml authors. The full license text is the MIT text reproduced under DigUp below.

## DigUp (Vault search engine)
`Sources/VaultSearch/` is adapted from DigUp's EmbeddingGemma 2 runtime (`LlamaEmbedder`, `ImageSizing`, the media
readers and the scoring), along with `scripts/build-llama.sh` and its patch. https://github.com/ARahim3/DigUp
MIT License, full text in `Sources/VaultSearch/LICENSE-DigUp`:

    Copyright (c) 2026 Abdur Rahim

    Permission is hereby granted, free of charge, to any person obtaining a copy
    of this software and associated documentation files (the "Software"), to deal
    in the Software without restriction, including without limitation the rights
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
    copies of the Software, and to permit persons to whom the Software is
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
    SOFTWARE.

## EmbeddingGemma 2 (model, not shipped)
The Vault's search model is not inside the app. Toolbox uses the copy DigUp already downloaded, or downloads
ggml-org's Q8_0 GGUF conversion of google/embeddinggemma-2 from Hugging Face once, on request. The model is under
Google's Gemma terms of use: https://ai.google.dev/gemma/terms

## WindowFlow

Windows Manager adapts WindowFlow 0.3.0 (https://github.com/stozo04/WindowFlow).

MIT License

Copyright (c) 2026 WindowFlow contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Meeting speech recognition

Toolbox includes the macOS arm64 runtime from [NVIDIA NeMo-Speech.cpp v0.3.1](https://github.com/NVIDIA/NeMo-Speech.cpp/releases/tag/v0.3.1).
The runtime, its license, notice, third-party notices and component licenses are distributed together under `Contents/Resources/Licenses/nemo-speech` in the application bundle.

Optional speech model files are obtained separately from NVIDIA on Hugging Face.
[Nemotron 3.5 ASR](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b) and [Nemotron 3 Diarization](https://huggingface.co/nvidia/Nemotron-3-Diarization) use the NVIDIA Open Model License.
[Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) is by NVIDIA, licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Toolbox uses the NVIDIA-provided quantized weights without modification.
