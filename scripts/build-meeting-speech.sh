#!/bin/bash
# Install NVIDIA's pinned Metal runtime and build only the small C bridge. No user audio or weights are part of a build.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
contents="${1:?Expected the path to a Toolbox app Contents folder}"
cache="$root/build/meeting-speech"
asset="nemo-speech-0.3.1-macos-aarch64-metal"
archive="$cache/$asset.tar.gz"
digest="97f776f7dfb2c17c591105b1fab5125908ce7ac235d8d34fe0193e47595df326"
out="$contents/Frameworks"
mkdir -p "$cache" "$out" "$contents/Resources/Licenses"
temp="$(mktemp -d "$cache/build.XXXXXXXX")"
trap 'rm -rf "$temp"' EXIT
verify() { printf '%s  %s\n' "$digest" "$1" | shasum -a 256 -c -; }

if ! [ -f "$archive" ] || ! verify "$archive"; then
  curl --fail --location --retry 3 --proto '=https' --proto-redir '=https' \
    "https://github.com/NVIDIA/NeMo-Speech.cpp/releases/download/v0.3.1/$asset.tar.gz" -o "$temp/runtime.tar.gz"
  verify "$temp/runtime.tar.gz"
  mv "$temp/runtime.tar.gz" "$archive"
fi
tar -xzf "$archive" -C "$temp"
runtime="$temp/$asset"
cp -R "$runtime/share/licenses/nemo-speech" "$contents/Resources/Licenses/"
# Copy the actual Mach-O files named by LC_LOAD_DYLIB. Do not ship absolute build paths or symlinks.
for lib in nemo_speech_asr_c.2 nemo_speech_asr nemo_speech_text_normalization nemo_speech_speechlm \
    ggml.0 ggml-cpu.0 ggml-base.0 ggml-metal.0 ggml-blas.0 llama.0 llama-common.0; do
  cp -L "$runtime/lib/lib$lib.dylib" "$out/"
done
xcrun clang++ -arch arm64 -mmacosx-version-min=14.0 -std=c++17 -O3 -Wall -Wextra -Werror -fvisibility=hidden -dynamiclib \
  -I"$runtime/include" -L"$runtime/lib" -Wl,-rpath,@loader_path -Wl,-install_name,@rpath/MeetingSpeech.dylib \
  "$root/scripts/meeting-speech.cpp" -lnemo_speech_asr_c -o "$out/MeetingSpeech.dylib"
