#!/bin/bash
set -e
cd "$(dirname "$0")"
unset LIBRARY_PATH CPATH LDFLAGS CFLAGS CXXFLAGS
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT
VERSION="1.9.6"
MODEL="ggml-small-q5_1.bin"
SUM="ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb"
MODELS="$HOME/Library/Application Support/LyricWall/Models"
W="${WHISPER_SRC:-$WORK/whisper.cpp}"
B="$WORK/build"
[ -d "$W" ] || git clone -q --depth 1 --branch "v$VERSION" https://github.com/ggml-org/whisper.cpp "$W"
cmake -S "$W" -B "$B" -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
  -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=OFF -DGGML_BLAS=ON -DGGML_OPENMP=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF \
  -DWHISPER_BUILD_SERVER=OFF -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 >/dev/null
cmake --build "$B" -j4 --target whisper >/dev/null
OBJECTS=()
while IFS= read -r o; do OBJECTS+=("$o"); done < <(find "$B/src" -name '*.o' ! -name 'whisper.cpp.o' ! -name 'parakeet*')
/usr/bin/clang++ -std=c++17 -O2 -w -mmacosx-version-min=14.0 -DWHISPER_VERSION="\"$VERSION\"" -I"$W/src" -I"$W/include" -I"$W/ggml/include" \
  align.cpp "${OBJECTS[@]}" $(find "$B/ggml" -name '*.a') -framework Accelerate -framework Foundation -o lyric-align
EXTRA="$(otool -L lyric-align | awk '/libunwind/{print $1}')"
[ -z "$EXTRA" ] || install_name_tool -change "$EXTRA" /usr/lib/system/libunwind.dylib lyric-align
codesign --force --sign - lyric-align
mkdir -p "$MODELS"
if [ ! -f "$MODELS/$MODEL" ]; then
  curl -fL --retry 3 -o "$MODELS/$MODEL.part" "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$MODEL"
  echo "$SUM  $MODELS/$MODEL.part" | shasum -a 256 -c -
  mv "$MODELS/$MODEL.part" "$MODELS/$MODEL"
fi
echo "Done: $(pwd)/lyric-align"
