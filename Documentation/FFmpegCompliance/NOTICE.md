# FFmpeg and FFmpegKitNext Notice

Salt uses FFmpeg 9.0.2 and FFmpegKitNext 9.0.2 for media inspection,
playback, and transcoding. FFmpeg is copyright the FFmpeg developers and is
licensed under the GNU Lesser General Public License, version 2.1 or later.
FFmpegKitNext is distributed under the GNU Lesser General Public License,
version 3.

This distribution was configured with `CONFIG_GPL=0`, `CONFIG_NONFREE=0`, and
`CONFIG_VERSION3=1`. No GPL-only or nonfree FFmpeg components are enabled.

The unmodified upstream source is available from:

- https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz
- https://github.com/arthenica/ffmpeg-kit-next/tree/v9.0.2

Salt's reproducible Apple-platform build script is `Scripts/build-ffmpeg-ios.sh`.
The exact license texts for FFmpeg, FFmpegKitNext, and incorporated third-party
libraries are in this directory and are also included in the application.

FFmpeg and the enabled codec libraries are provided without warranty. Codec,
format, and encryption implementations may be covered by patents or other
rights in some territories. Distribution does not grant a patent license.
Distributors are responsible for evaluating their products, use cases, and
territories with qualified counsel or the applicable licensing pools.

