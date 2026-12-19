# mdex-server-ffmpeg

Hardware ffmpeg builds for the Superserver Docker image, built on GitHub Actions from the pinned sources in `versions.env`:

- `ffmpeg-hw-amd64.tar.xz`: upstream FFmpeg with NVIDIA NVENC/NVDEC (host driver 470.57.02 or newer).
- `ffmpeg-hw-arm64.tar.xz`: ffmpeg-rockchip with Rockchip MPP (needs the Rockchip kernel, `/dev/mpp_service`).

Both also decode MPEG-H 3D Audio with the Fraunhofer decoder library, which they load at run time from `$MPEGHDEC_LIBRARY` (else `libmpeghdec.so`) and never ship: without it they work as usual and only MPEG-H decoding fails (`patches/libmpeghdec.patch`, which also adds a `target_layout` decoder option).

Both are FFmpeg 9.1 LGPL-3.0 builds; the sources are the upstream repositories at the commits in `versions.env`. Push a `v*` tag to publish a release.
