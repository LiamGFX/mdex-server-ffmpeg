#!/bin/bash
# Builds one hardware ffmpeg for the Superserver image and packs it as
# out/ffmpeg-hw-<arch>.tar.xz (+ .sha256). Run inside debian:bookworm, the
# same Debian the Superserver image uses, so the system libraries it links
# are the ones the image already has through Debian's/Raspberry Pi's ffmpeg
# packages. The external libraries are the shared mdex minimum every mdex
# ffmpeg carries (TLS, dav1d, libvpx, libass/freetype/fribidi/harfbuzz,
# libxml2, libzvbi) plus opus and lame for audio conversion.
#   nvidia   (amd64): NVENC/NVDEC/CUVID
#   rockchip (arm64): Rockchip MPP encode/decode (needs the Rockchip kernel)
# The image keeps its normal ffmpeg; a wrapper runs this one only when the
# device it needs exists, so machines without the hardware are unaffected.
set -euo pipefail
variant=$1
here=$(cd "$(dirname "$0")" && pwd)
. "$here/versions.env"
prefix=/opt/ffmpeg-hw
src=/tmp/src
mkdir -p "$src" "$here/out"

apt-get update
apt-get install -y --no-install-recommends \
  build-essential pkg-config nasm git ca-certificates cmake xz-utils \
  libdrm-dev libopus-dev libmp3lame-dev libdav1d-dev libass-dev libfreetype-dev \
  libgnutls28-dev libvpx-dev libxml2-dev libfribidi-dev libharfbuzz-dev libzvbi-dev

case "$variant" in
  nvidia)
    arch=amd64
    git clone --depth 1 -b "$NV_CODEC_HEADERS_TAG" \
      https://github.com/FFmpeg/nv-codec-headers.git "$src/nv-codec-headers"
    make -C "$src/nv-codec-headers" install PREFIX=/usr/local
    git clone --depth 1 -b "$FFMPEG_TAG" https://github.com/FFmpeg/FFmpeg.git "$src/ffmpeg"
    # NVENC/NVDEC load the driver's libraries at run time (nothing NVIDIA
    # is linked or shipped), so no --enable-nonfree is needed.
    hw="--enable-ffnvcodec --enable-nvenc --enable-nvdec --enable-cuvid"
    ldflags=""
    ;;
  rockchip)
    arch=arm64
    git init -q "$src/mpp"
    git -C "$src/mpp" fetch -q --depth 1 https://github.com/nyanmisaka/mpp.git "$MPP_COMMIT"
    git -C "$src/mpp" checkout -q FETCH_HEAD
    cmake -S "$src/mpp" -B "$src/mpp/build" -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX="$prefix" -DBUILD_SHARED_LIBS=ON -DBUILD_TEST=OFF
    cmake --build "$src/mpp/build" -j"$(nproc)"
    cmake --install "$src/mpp/build"
    git init -q "$src/ffmpeg"
    git -C "$src/ffmpeg" fetch -q --depth 1 \
      https://github.com/nyanmisaka/ffmpeg-rockchip.git "$FFMPEG_ROCKCHIP_COMMIT"
    git -C "$src/ffmpeg" checkout -q FETCH_HEAD
    export PKG_CONFIG_PATH="$prefix/lib/pkgconfig"
    # rkmpp is an Apache-2.0 library, which FFmpeg accepts only under
    # (L)GPL version 3, hence --enable-version3 below.
    hw="--enable-rkmpp"
    # Find the bundled MPP library from ffmpeg's own folder at run time.
    ldflags="-Wl,-rpath,$prefix/lib"
    ;;
  *) echo "usage: build.sh nvidia|rockchip" >&2; exit 2 ;;
esac

cd "$src/ffmpeg"
# LGPL build (no --enable-gpl); ffmpeg's own libraries are linked in
# statically so they can't clash with the image's system ffmpeg libraries.
./configure --prefix="$prefix" --disable-doc --disable-ffplay \
  --enable-version3 --enable-libdrm \
  --enable-libopus --enable-libmp3lame --enable-libdav1d \
  --enable-libass --enable-libfreetype \
  --enable-gnutls --enable-libvpx --enable-libxml2 \
  --enable-libfribidi --enable-libharfbuzz --enable-libzvbi \
  --extra-ldflags="$ldflags" $hw
make -j"$(nproc)"
make install
strip "$prefix/bin/ffmpeg" "$prefix/bin/ffprobe"
rm -rf "$prefix/include" "$prefix/share" "$prefix/lib/pkgconfig" "$prefix/lib"/*.a
"$prefix/bin/ffmpeg" -hide_banner -version | head -1

out="$here/out/ffmpeg-hw-$arch.tar.xz"
tar -C /opt -cJf "$out" ffmpeg-hw
(cd "$here/out" && sha256sum "$(basename "$out")" > "$(basename "$out").sha256")
