# Relinking Salt with a Modified FFmpeg

Salt links FFmpeg as separate XCFrameworks through the local `SaltFFmpeg` Swift
package. To build a modified version:

1. Obtain FFmpeg 9.0.2 and FFmpegKitNext 9.0.2 from the source locations in
   `BUILD-AND-SOURCE.md`.
2. Apply your changes to those sources.
3. Set `FFMPEG_KIT_SRC` to the modified FFmpegKitNext checkout and run
   `Scripts/build-ffmpeg-ios.sh` from the Salt repository.
4. Replace `LocalPackages/SaltFFmpeg` with the generated XCFramework package.
5. Build Salt in Xcode using the same deployment target and architectures.
6. Sign the resulting application with your own Apple development or
   distribution identity before installing it on an Apple device.

Apple code signing prevents an end user from replacing a framework inside a
previously signed App Store package. Consequently, each public binary release
must be accompanied by the Corresponding Application Code or relinkable object
files, build scripts, and installation information needed to produce and sign
a new combined work with a modified, interface-compatible FFmpeg. Publishing
the Salt source revision used for the release satisfies the application-code
portion when it contains all files required to rebuild that release.

Do not remove or disable reverse-engineering permissions where the LGPL
requires them for debugging modifications to the LGPL-covered libraries.

