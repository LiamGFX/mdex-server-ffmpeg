# mdex-server-ffmpeg

Hardware ffmpeg builds for the Superserver Docker image, built on GitHub Actions from the pinned sources in `versions.env`:

- `ffmpeg-hw-amd64.tar.xz`: upstream FFmpeg with NVIDIA NVENC/NVDEC (host driver 470.57.02 or newer).
- `ffmpeg-hw-arm64.tar.xz`: ffmpeg-rockchip with Rockchip MPP (needs the Rockchip kernel, `/dev/mpp_service`).

Both are FFmpeg 9.1 LGPL-3.0 builds; the sources are the upstream repositories at the commits in `versions.env`. Push a `v*` tag to publish a release.
