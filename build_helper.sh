#!/bin/bash
# Builds the encoder helper's ffmpeg: the one that runs on a Windows PC or a
# Mac itself, outside Docker, because a Linux container can't reach their
# video encoders. Packs it as out/ffmpeg-helper-<os>-<arch>.tar.xz (+ .sha256).
#   windows: Media Foundation (and NVIDIA on x64); run in an MSYS2 CLANG64
#            or CLANGARM64 shell
#   macos:   VideoToolbox; run on an Apple silicon Mac for both kinds
#            (macos arm64, macos x64). Intel is built there too because
#            Homebrew, which the tools come from, dropped Intel in September
#            2026 and GitHub drops its Intel Macs in 2027. Rosetta runs the
#            checks on the Intel program.
# On Windows the shell decides the architecture.
#
# It is one program that needs nothing installed. It only encodes video:
# sound, subtitles and MPEG-H stay on the server, so it leaves out most of
# the libraries build.sh has, and TLS too, because the video comes from
# mdex-server over the home network's plain HTTP, as it does for casting.
set -euo pipefail
usage="usage: build_helper.sh windows | macos arm64 | macos x64"
os=${1:-}
here=$(cd "$(dirname "$0")" && pwd)
. "$here/versions.env"
work=$here/work
src=$work/src
prefix=$work/deps            # the static libraries, not shipped
package=$work/ffmpeg-helper  # what is shipped
rm -rf "$work"
mkdir -p "$src" "$prefix" "$package" "$here/out"

# Taken as they are named by the pinned tags, with their submodules (zimg
# has one).
fetch() {
  git -c advice.detachedHead=false clone -q --depth 1 -b "$2" \
    --recurse-submodules --shallow-submodules "$1" "$src/$3"
}

export CC=clang CXX=clang++
zimg_host=()
dav1d_cross=()
filters=
case "$os" in
  windows)
    case "${MSYSTEM:-}" in
      CLANGARM64) arch=arm64; ff_arch=aarch64 ;;
      CLANG64)    arch=x64;   ff_arch=x86_64 ;;
      *) echo "run this in a CLANG64 or CLANGARM64 shell" >&2; exit 2 ;;
    esac
    # Named by MSYS2; zimg's configure would guess it from the wrong uname.
    zimg_host=(--build="$MSYSTEM_CHOST" --host="$MSYSTEM_CHOST")
    exe=.exe
    jobs=$(nproc)
    hw=(--target-os=mingw32 --disable-pthreads --enable-w32threads
        --enable-mediafoundation --enable-d3d11va --enable-dxva2)
    encoders="h264_mf hevc_mf"
    if [ "$arch" = x64 ]; then
      fetch https://github.com/FFmpeg/nv-codec-headers.git "$NV_CODEC_HEADERS_TAG" nv-codec-headers
      make -C "$src/nv-codec-headers" install PREFIX="$prefix"
      # NVENC/NVDEC load the driver's libraries at run time (nothing NVIDIA
      # is linked or shipped).
      # cuda-llvm: clang compiles the filters that resize and deinterlace on
      # the card.
      hw+=(--enable-ffnvcodec --enable-nvenc --enable-nvdec --enable-cuvid --enable-cuda-llvm)
      encoders="$encoders h264_nvenc hevc_nvenc"
      filters="scale_cuda yadif_cuda"
    fi
    # The compiler's own runtime goes into the program: other computers
    # don't have MSYS2's.
    ldflags=-static
    ;;
  macos)
    exe=
    jobs=$(sysctl -n hw.ncpu)
    hw=(--enable-videotoolbox)
    # MACOSX_DEPLOYMENT_TARGET: the oldest macOS the program starts on, the
    # first one for Apple silicon and the app's own minimum on Intel.
    case "${2:-}" in
      arm64)
        arch=arm64; ff_arch=aarch64
        export MACOSX_DEPLOYMENT_TARGET=11.0
        ;;
      x64)
        arch=x64; ff_arch=x86_64
        export MACOSX_DEPLOYMENT_TARGET=10.15
        CC="clang -arch x86_64"
        CXX="clang++ -arch x86_64"
        zimg_host=(--host=x86_64-apple-darwin)
        hw+=(--enable-cross-compile --target-os=darwin --host-cc=clang)
        cat > "$work/intel-mac.txt" <<'EOF'
[binaries]
c = ['clang', '-arch', 'x86_64']
ar = 'ar'
strip = 'strip'
[host_machine]
system = 'darwin'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF
        dav1d_cross=(--cross-file "$work/intel-mac.txt")
        ;;
      *) echo "$usage" >&2; exit 2 ;;
    esac
    encoders="h264_videotoolbox hevc_videotoolbox"
    ldflags=
    ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
# Only our own libraries are looked for, not what Homebrew has.
export PKG_CONFIG_LIBDIR=$prefix/lib/pkgconfig

# ${a[@]+"${a[@]}"} below: macOS' bash 3.2 calls an empty array unset.

fetch https://github.com/videolan/dav1d.git "$DAV1D_TAG" dav1d
meson setup "$src/dav1d/build" "$src/dav1d" --prefix="$prefix" --libdir=lib \
  --buildtype=release --default-library=static \
  -Denable_tools=false -Denable_tests=false \
  ${dav1d_cross[@]+"${dav1d_cross[@]}"}
ninja -C "$src/dav1d/build" install

fetch https://github.com/sekrit-twc/zimg.git "$ZIMG_TAG" zimg
(
  cd "$src/zimg"
  ./autogen.sh
  # STL_LIBS: zimg is C++ and would name GCC's C++ library for the programs
  # that use it. ffmpeg is linked by the C++ compiler below instead (--ld),
  # which adds the right one by itself.
  # -include exception: zimg 3.0.6 uses std::exception_ptr without naming
  # its header, which newer C++ libraries (MSYS2's) no longer add for it.
  # Fixed in zimg after 3.0.6; -O2 is what its configure would set.
  ./configure --prefix="$prefix" --disable-shared --enable-static STL_LIBS= \
    CXXFLAGS="-O2 -include exception" ${zimg_host[@]+"${zimg_host[@]}"}
  make -j"$jobs"
  make install
)

fetch https://github.com/FFmpeg/FFmpeg.git "$FFMPEG_TAG" ffmpeg
(
  cd "$src/ffmpeg"
  # LGPL (no --enable-gpl). --disable-autodetect: only what is named here
  # goes in, whatever the build computer happens to have installed.
  ./configure --prefix="$prefix" --arch="$ff_arch" --cc="$CC" --cxx="$CXX" --ld="$CXX" \
    --pkg-config=pkg-config --pkg-config-flags=--static \
    --extra-ldflags="$ldflags" \
    --disable-autodetect --disable-doc --disable-ffplay --disable-ffprobe \
    --enable-libdav1d --enable-libzimg "${hw[@]}" \
    || { tail -n 40 ffbuild/config.log; exit 1; }
  make -j"$jobs"
)
program=$package/ffmpeg$exe
cp "$src/ffmpeg/ffmpeg$exe" "$program"
strip "$program"

# The licences of what is inside go with it.
mkdir "$package/licences"
cp "$src/ffmpeg/COPYING.LGPLv2.1" "$package/licences/FFmpeg.txt"
cp "$src/dav1d/COPYING" "$package/licences/dav1d.txt"
cp "$src/zimg/COPYING" "$package/licences/zimg.txt"

# Checked before it is packed, on the finished program.
"$program" -hide_banner -version | head -n 1
listing=$("$program" -hide_banner -encoders)
for name in $encoders; do
  grep -q " $name " <<<"$listing" || { echo "encoder $name is missing" >&2; exit 1; }
done
listing=$("$program" -hide_banner -filters)
for name in $filters; do
  grep -q " $name " <<<"$listing" || { echo "filter $name is missing" >&2; exit 1; }
done
# A second of made-up HDR10 through the server's tone mapping
# (video_transcode.py, _TONE_MAP_CHAIN).
"$program" -hide_banner -v error -f lavfi \
  -i "testsrc2=d=1,format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc:range=tv" \
  -vf "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p" \
  -f null -
# It may need only what every Windows or macOS has.
if [ "$os" = windows ]; then
  needed=$(objdump -p "$program" | awk '/DLL Name:/ {print $3}')
  for dll in $needed; do
    if [ -e "$MINGW_PREFIX/bin/$dll" ]; then
      echo "$dll is MSYS2's, not part of Windows" >&2
      exit 1
    fi
  done
else
  if otool -L "$program" | tail -n +2 | grep -vE '^[[:space:]]+(/usr/lib/|/System/Library/)'; then
    echo "the libraries above are not part of macOS" >&2
    exit 1
  fi
fi

out=$here/out/ffmpeg-helper-$os-$arch.tar.xz
tar -C "$work" -cJf "$out" ffmpeg-helper
cd "$here/out"
name=$(basename "$out")
# macOS has shasum, MSYS2 has sha256sum; both write the same line.
if command -v sha256sum >/dev/null; then
  sha256sum "$name" > "$name.sha256"
else
  shasum -a 256 "$name" > "$name.sha256"
fi
