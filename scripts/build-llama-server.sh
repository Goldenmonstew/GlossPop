#!/usr/bin/env bash
set -euo pipefail

# Builds the llama-server helper that GlossPop bundles for on-device sentence translation.
# The build is pinned to one llama.cpp release, statically linked, Metal-accelerated and
# Apple silicon only. It needs no network at run time: the server only listens on loopback,
# so HTTPS, the chat web page, subprocess tools and build-time downloads are all switched off.
#
# Output (reused while the pin is unchanged):
#   build/llama-server/llama-server     the stripped executable
#   build/llama-server/licenses/        llama.cpp and vendored licences, bundled with the app
#
# Requires git and cmake (brew install cmake). Override the output folder with
# LLAMA_SERVER_OUTPUT=<folder>.

LLAMA_CPP_TAG="v1.1.1"
LLAMA_CPP_COMMIT="1579b02545274244eb159d204218d8dfab37baf0"
LLAMA_CPP_REPOSITORY="https://github.com/ggml-org/llama.cpp.git"
DEPLOYMENT_TARGET="15.0"
# Bump when the build flags below change, so a cached helper is rebuilt.
RECIPE="3"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT="${LLAMA_SERVER_OUTPUT:-$ROOT/build/llama-server}"
HELPER="$OUTPUT/llama-server"
STAMP="$OUTPUT/llama-server.stamp"
PIN="$LLAMA_CPP_TAG $LLAMA_CPP_COMMIT macos-$DEPLOYMENT_TARGET-arm64 recipe-$RECIPE"

if [[ -x "$HELPER" && -f "$STAMP" && "$(cat "$STAMP")" == "$PIN" ]]; then
  echo "✓ llama-server $LLAMA_CPP_TAG is already built: $HELPER"
  exit 0
fi

command -v cmake >/dev/null || { echo "✗ cmake not found — install it with: brew install cmake"; exit 1; }
command -v git >/dev/null || { echo "✗ git not found"; exit 1; }

WORK="$OUTPUT/work"
# Compiled-in source paths (assert and log messages use __FILE__) are mapped away from the build
# folder, so the shipped helper does not carry the builder's home folder. The map is passed as a
# plain compiler flag, which cannot hold a space.
[[ "$WORK" != *[[:space:]]* ]] || { echo "✗ the build folder path must not contain spaces: $WORK"; exit 1; }
PREFIX_MAP="-ffile-prefix-map=$WORK/="
rm -rf "$WORK" "$HELPER" "$STAMP" "$OUTPUT/licenses"
mkdir -p "$WORK"

echo "▶ fetch llama.cpp $LLAMA_CPP_TAG"
git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$LLAMA_CPP_TAG" \
  "$LLAMA_CPP_REPOSITORY" "$WORK/src"
FETCHED="$(git -C "$WORK/src" rev-parse HEAD)"
if [[ "$FETCHED" != "$LLAMA_CPP_COMMIT" ]]; then
  echo "✗ $LLAMA_CPP_TAG resolved to $FETCHED, expected $LLAMA_CPP_COMMIT"
  exit 1
fi

echo "▶ configure"
# GGML_NATIVE=OFF keeps the Apple M1 baseline, so the helper runs on every Apple silicon Mac.
# GGML_OPENMP=OFF stops CMake from picking up a Homebrew libomp that users would not have.
cmake -S "$WORK/src" -B "$WORK/build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
  -DCMAKE_C_FLAGS="-mcpu=apple-m1 $PREFIX_MAP" \
  -DCMAKE_CXX_FLAGS="-mcpu=apple-m1 $PREFIX_MAP" \
  -DCMAKE_OBJC_FLAGS="$PREFIX_MAP" \
  -DCMAKE_OBJCXX_FLAGS="$PREFIX_MAP" \
  -DCMAKE_EXE_LINKER_FLAGS="-Wl,-dead_strip" \
  -DBUILD_SHARED_LIBS=OFF \
  -DGGML_NATIVE=OFF \
  -DGGML_METAL=ON \
  -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_OPENMP=OFF \
  -DGGML_CCACHE=OFF \
  -DLLAMA_OPENSSL=OFF \
  -DLLAMA_SUBPROCESS=OFF \
  -DLLAMA_BUILD_UI=OFF \
  -DLLAMA_USE_PREBUILT_UI=OFF \
  -DLLAMA_BUILD_SERVER=ON \
  -DLLAMA_BUILD_TOOLS=ON \
  -DLLAMA_BUILD_APP=OFF \
  -DLLAMA_BUILD_EXAMPLES=OFF \
  -DLLAMA_BUILD_TESTS=OFF \
  >"$WORK/configure.log"

echo "▶ build (a few minutes)"
cmake --build "$WORK/build" --config Release --target llama-server -j "$(sysctl -n hw.ncpu)" \
  >"$WORK/build.log"

BUILT="$WORK/build/bin/llama-server"
[[ -x "$BUILT" ]] || { echo "✗ build produced no llama-server (see $WORK/build.log)"; exit 1; }

echo "▶ strip and check"
cp "$BUILT" "$WORK/llama-server"
strip "$WORK/llama-server"
# Stripping drops the linker's ad hoc signature; Apple silicon refuses to run unsigned code.
codesign --force --sign - "$WORK/llama-server"

ARCHS="$(lipo -archs "$WORK/llama-server")"
[[ "$ARCHS" == "arm64" ]] || { echo "✗ unexpected architectures: $ARCHS"; exit 1; }
LINKED="$(otool -L "$WORK/llama-server" | tail -n +2 | awk '{print $1}')"
if grep -vE '^(/usr/lib/|/System/Library/)' <<<"$LINKED"; then
  echo "✗ llama-server links libraries outside the system (listed above)"
  exit 1
fi
for folder in "$WORK" "${HOME:-}"; do
  [[ -n "$folder" && "$folder" != "/" ]] || continue
  if strings -a "$WORK/llama-server" | grep -qF -- "$folder/"; then
    echo "✗ llama-server contains paths under $folder"
    exit 1
  fi
done
"$WORK/llama-server" --version >/dev/null 2>&1 || { echo "✗ llama-server --version failed"; exit 1; }
HELP="$("$WORK/llama-server" --help 2>&1)" || { echo "✗ llama-server --help failed"; exit 1; }
for flag in --api-key-file --alias --sleep-idle-seconds; do
  grep -q -- "$flag" <<<"$HELP" || { echo "✗ llama-server lacks $flag"; exit 1; }
done

mkdir -p "$OUTPUT/licenses"
cp "$WORK/src/LICENSE" "$OUTPUT/licenses/llama.cpp.txt"
cp "$WORK/src/licenses/LICENSE-jsonhpp" "$OUTPUT/licenses/nlohmann-json.txt"
cp "$WORK/src/vendor/cpp-httplib/LICENSE" "$OUTPUT/licenses/cpp-httplib.txt"
cp "$WORK/src/vendor/hash/sha256/LICENSE" "$OUTPUT/licenses/sha256.txt"
cp "$WORK/src/vendor/hash/xxhash/LICENSE" "$OUTPUT/licenses/xxhash.txt"
cp "$WORK/src/vendor/hash/rotate-bits/LICENSE.md" "$OUTPUT/licenses/rotate-bits.txt"

mv "$WORK/llama-server" "$HELPER"
echo "$PIN" >"$STAMP"
rm -rf "$WORK"
echo "✓ built $HELPER ($(du -h "$HELPER" | awk '{print $1}'))"
