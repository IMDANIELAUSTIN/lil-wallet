# Build and Corresponding Source Information

## Versions

- FFmpeg: 9.0.2
- FFmpegKitNext: 9.0.2
- Deployment target: iOS 17.0
- Architectures: arm64 device and arm64 simulator

## Configuration

The build is produced by `Scripts/build-ffmpeg-ios.sh`. The script records the
complete enabled library set and creates the XCFrameworks used by Salt. Its
FFmpeg configuration has GPL and nonfree components disabled.

Enabled optional libraries include dav1d, SVT-AV1, libvpx, VVenc, Opus,
libass, zimg, soxr, OpenSSL, SRT, and their required text/font/image support
libraries. Their license texts accompany this notice.

## Source availability

The preferred source locations are:

- FFmpeg 9.0.2: https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz
- FFmpegKitNext 9.0.2: https://github.com/arthenica/ffmpeg-kit-next/tree/v9.0.2
- Salt build integration: https://github.com/IMDANIELAUSTIN/lil-wallet

Preserve a copy of the exact source archives, this build script, any local
patches, and the relinkable Salt application materials for every distributed
Salt release for at least the period required by the applicable LGPL version.

