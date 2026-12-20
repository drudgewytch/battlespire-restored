#!/usr/bin/env bash
# Builds innoextract (https://constexpr.org/innoextract/, zlib licence), which unpacks GOG's Windows installers, for the
# macOS and Linux downloads: build_innoextract.sh <output folder>. The sources are pinned by SHA-256. Boost and liblzma are linked in;
# zlib and bzip2 come with macOS; on Linux
# they and the C++ runtime are linked in too. Needs cmake and a C++ compiler (Linux: zlib1g-dev, libbz2-dev).
set -euo pipefail
out=$(mkdir -p "$1" && cd "$1" && pwd); work="$out/work"; mkdir -p "$work"
jobs=$(getconf _NPROCESSORS_ONLN)
export MACOSX_DEPLOYMENT_TARGET=13.0
more=()
[ "$(uname)" = Linux ] && more=(-DZLIB_USE_STATIC_LIBS=ON -DBZip2_USE_STATIC_LIBS=ON "-DCMAKE_EXE_LINKER_FLAGS=-static-libstdc++ -static-libgcc"
  -DZLIB_LIBRARY=/usr/lib/x86_64-linux-gnu/libz.a -DBZIP2_LIBRARY_RELEASE=/usr/lib/x86_64-linux-gnu/libbz2.a)
get() {   # url sha256 file
  [ -f "$work/$3" ] || curl -sSfL -o "$work/$3" "$1"
  echo "$2  $work/$3" | shasum -a 256 -c - >/dev/null || { echo "$3 does not match its pin"; rm -f "$work/$3"; exit 1; }
}
COMMIT=6e9e34ed0876014fdb46e684103ef8c3605e382e     # 1.9 and later fixes for GOG's installers
get "https://github.com/dscharrer/innoextract/archive/$COMMIT.tar.gz" 4d885b27e452dcb137a9d97736b19478447f172bcfed1aa98d80138e9a4c08ae innoextract.tar.gz
get https://github.com/tukaani-project/xz/releases/download/v5.8.5/xz-5.8.5.tar.gz 7393bd41ebac79c9817547f27b599a55db5574978f5902453f5a9e6665fec789 xz.tar.gz
get https://github.com/boostorg/boost/releases/download/boost-1.88.0/boost-1.88.0-b2-nodocs.tar.xz ad9ce2c91bc0977a7adc92d51558f3b9c53596bb88246a280175ebb475da1762 boost.tar.xz
cd "$work"
for a in innoextract.tar.gz xz.tar.gz boost.tar.xz; do tar xf "$a" & done; wait
( cd xz-5.8.5 && ./configure -q --prefix="$work/deps" --disable-shared --enable-static --disable-doc --disable-nls \
    --disable-xz --disable-xzdec --disable-lzmadec --disable-lzmainfo --disable-scripts && make -s -j"$jobs" install ) > xz.log 2>&1 &
xz=$!
( cd boost-1.88.0 && ./bootstrap.sh --with-libraries=iostreams,filesystem,date_time,system,program_options --prefix="$work/deps" \
  && ./b2 -q -d0 -j"$jobs" link=static variant=release threading=multi cxxflags="-std=c++17 -fPIC" \
     -sNO_LZMA=1 -sNO_ZSTD=1 install ) > boost.log 2>&1 || { tail -30 boost.log; exit 1; }
wait $xz || { tail -30 xz.log; exit 1; }
cmake -S "innoextract-$COMMIT" -B inno -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$work/deps" -DBOOST_ROOT="$work/deps" \
  -DBoost_USE_STATIC_LIBS=ON -DLZMA_USE_STATIC_LIBS=ON -DUSE_LTO=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5 ${more[@]+"${more[@]}"} > inno.log 2>&1 \
  && cmake --build inno -j "$jobs" >> inno.log 2>&1 || { tail -40 inno.log; exit 1; }
cp inno/innoextract "$out/innoextract"
[ "$(uname)" = Linux ] && strip "$out/innoextract"
{ cat "innoextract-$COMMIT/LICENSE"; printf '\n\nBoost C++ Libraries (linked in)\n\n'; cat boost-1.88.0/LICENSE_1_0.txt
  printf '\n\nliblzma, from XZ Utils (linked in)\n\n'; cat xz-5.8.5/COPYING xz-5.8.5/COPYING.0BSD
  if [ "$(uname)" = Linux ]; then for l in zlib1g-dev libbz2-dev; do printf '\n\n%s (linked in)\n\n' "$l"; cat "/usr/share/doc/$l/copyright"; done; fi; } > "$out/LICENSE-innoextract.txt"
"$out/innoextract" --version | head -2
