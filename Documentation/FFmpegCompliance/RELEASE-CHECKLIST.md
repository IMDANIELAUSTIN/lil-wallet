# Salt Release Compliance Checklist (FFmpeg / LGPL)

Aligned with the [official FFmpeg compliance checklist](https://ffmpeg.org/legal.html).

> **Note:** This checklist and its accompanying scripts support compliance workflows and are not a substitute for jurisdiction-specific legal review.

## Before Every Public Binary Release

1. **Verify LGPL Build Configuration (`CONFIG_GPL=0`, `CONFIG_NONFREE=0`, `CONFIG_VERSION3=1`)**
   - Ensure `LocalPackages/SaltFFmpeg/` was built with `Scripts/build-ffmpeg-ios.sh` (shared dynamic XCFrameworks, no GPL-only or nonfree components).
2. **Commit & Tag Exact Source Revision**
   - Commit all release changes so `git status` is clean and create an annotated tag (`git tag -a vX.Y.Z -m "Salt vX.Y.Z"`).
3. **Generate Release Compliance Bundle**
   - Run:
     ```bash
     Scripts/package-release-compliance.sh --tag vX.Y.Z --fetch-upstream --archive-path /path/to/Salt.xcarchive
     ```
   - Confirm it verifies `--enable-version3`, `--enable-shared`, absence of `--enable-gpl` / `--enable-nonfree`, and presence of `Salt.app/FFmpegCompliance/` in the `.xcarchive`.
4. **Publish Matching Source & Notices Alongside Every Binary Release**
   - Upload `salt-corresponding-source-<tag>-<sha>.tar.gz`, `FFmpegCompliance/`, `RELEASE-MANIFEST.json`, `RELEASE-NOTES-FFMPEG.md`, and `SHA256SUMS.txt` (and retain upstream `ffmpeg-9.0.2.tar.xz` / `ffmpeg-kit-next-v9.0.2.tar.gz` archives for at least 3 years).
   - Link the matching source revision in GitHub Releases and App Store release notes.
5. **Confirm Visible Notices on Download & Product-Support Pages**
   - Repository landing page: `README.md` (`FFmpeg & Open-Source Legal Notice`).
   - Hosted product-support & legal pages (`backend/src/index.ts`): `/support` and `/legal/ffmpeg`.
   - In-app screens: `Settings ▸ Acknowledgements ▸ FFmpeg 9 Legal & Source`, `Settings ▸ Support Center`, `Settings ▸ Media Engine & Codecs`, and `Settings ▸ Terms of Service`.
6. **Confirm No Reverse-Engineering Prohibition for LGPL Debugging**
   - Verify Terms of Service / EULA (`TermsOfServiceView.swift`) and distribution copy explicitly permit reverse engineering to the extent required for debugging modifications to LGPL-covered libraries.
