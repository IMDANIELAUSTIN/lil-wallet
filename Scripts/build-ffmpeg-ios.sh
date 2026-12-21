#!/usr/bin/env bash
#
# build-ffmpeg-ios.sh
# Builds iOS-only (arm64 + arm64-simulator) LGPL v3.0 FFmpeg 9.0.2 & FFmpegKitNext
# XCFrameworks + local Swift Package into LocalPackages/SaltFFmpeg/.
# Zero Android, React Native, Flutter, macOS, tvOS, visionOS, or x86_64 bloat.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FFMPEG_KIT_SRC="${FFMPEG_KIT_SRC:-/Users/imdanielaustin/Downloads/ffmpeg-kit-next-main}"
WORK_DIR="${REPO_ROOT}/.build-cache/ffmpeg-kit-next"
OUT_PKG_DIR="${REPO_ROOT}/LocalPackages/SaltFFmpeg"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
IOS_TARGET="${IOS_TARGET:-17.0}"

export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH}"
export SED="$(command -v gsed)"
export LIBTOOLIZE="$(command -v glibtoolize || true)"

echo "=== Salt iOS FFmpeg 9.0.2 (LGPL v3.0) Builder ==="
echo "Source : ${FFMPEG_KIT_SRC}"
echo "WorkDir: ${WORK_DIR}"
echo "Output : ${OUT_PKG_DIR}"
echo "Target : iOS ${IOS_TARGET} (arm64, arm64-simulator)"
echo "Jobs   : ${JOBS}"

if [[ ! -d "${FFMPEG_KIT_SRC}" ]]; then
  echo "ERROR: ffmpeg-kit-next source not found at ${FFMPEG_KIT_SRC}"
  echo "Set FFMPEG_KIT_SRC=/path/to/ffmpeg-kit-next-main and re-run."
  exit 1
fi

for tool in xcrun xcodebuild cmake pkg-config nasm yasm meson ninja autoconf automake autoreconf glibtoolize gperf gsed; do
  if ! command -v "${tool}" >/dev/null 2>&1; then
    echo "ERROR: Required build tool '${tool}' not found in PATH."
    echo "Install with: brew install autoconf automake libtool yasm nasm cmake pkg-config meson ninja gperf gnu-sed"
    exit 1
  fi
done

mkdir -p "${REPO_ROOT}/.build-cache"
if [[ ! -d "${WORK_DIR}" ]]; then
  echo "Staging clean copy of ffmpeg-kit-next (iOS-relevant sources & scripts)..."
  mkdir -p "${WORK_DIR}"
  # Copy only root scripts, apple/, scripts/, tools/, LICENSE, docs — skip android/flutter/react-native/linux/web/windows
  rsync -a \
    --exclude='android*' \
    --exclude='flutter*' \
    --exclude='react-native*' \
    --exclude='linux*' \
    --exclude='web*' \
    --exclude='windows*' \
    --exclude='prebuilt/' \
    --exclude='.git/' \
    "${FFMPEG_KIT_SRC}/" "${WORK_DIR}/"
fi

# Ensure git metadata exists so ios.sh's `git describe --tags --always` succeeds on a downloaded ZIP
if [[ ! -d "${WORK_DIR}/.git" ]]; then
  echo "Initializing temporary git tag v9.0.2 in staged build directory..."
  (
    cd "${WORK_DIR}"
    git init -q
    git config user.email "builder@salt.local"
    git config user.name "Salt Builder"
    git add -A
    git commit -q -m "Stage ffmpeg-kit-next v9.0.2 for iOS"
    git tag -f v9.0.2
  )
fi

cd "${WORK_DIR}"

echo "Launching ffmpeg-kit-next ios.sh (LGPL v3.0, Apple Silicon arm64 + arm64-simulator)..."
./ios.sh \
  --arch=arm64,arm64-simulator \
  --target="${IOS_TARGET}" \
  --no-bitcode \
  --jobs="${JOBS}" \
  -x --spm \
  --enable-lib-ios-videotoolbox \
  --enable-lib-ios-audiotoolbox \
  --enable-lib-ios-avfoundation \
  --enable-lib-ios-zlib \
  --enable-lib-ios-bzip2 \
  --enable-lib-ios-libiconv \
  --enable-lib-dav1d \
  --enable-lib-libsvtav1 \
  --enable-lib-libvpx \
  --enable-lib-vvenc \
  --enable-lib-opus \
  --enable-lib-libass \
  --enable-lib-zimg \
  --enable-lib-soxr \
  --enable-lib-openssl \
  --enable-lib-srt

XCF_SRC_DIR="$(find "${WORK_DIR}/prebuilt" -maxdepth 1 -type d -name 'bundle-apple-xcframework-ios*' | head -n 1)"
if [[ -z "${XCF_SRC_DIR}" || ! -d "${XCF_SRC_DIR}" ]]; then
  echo "ERROR: Could not locate generated XCFramework directory in ${WORK_DIR}/prebuilt"
  exit 1
fi

echo "Installing generated iOS XCFrameworks into ${OUT_PKG_DIR}..."
rm -rf "${OUT_PKG_DIR}"
mkdir -p "${OUT_PKG_DIR}"
cp -R "${XCF_SRC_DIR}/"*.xcframework "${OUT_PKG_DIR}/"

# Generate module.modulemap for each FFmpeg C library slice so CSaltFFmpegBridge can import headers cleanly
generate_modulemap() {
  local fw_dir="$1"
  local lib_name="$2"
  local umbrella="$3"
  local mod_dir="${fw_dir}/Modules"
  mkdir -p "${mod_dir}"
  cat > "${mod_dir}/module.modulemap" <<EOF
framework module ${lib_name} {
  umbrella header "${umbrella}"
  export *
}
EOF

  # FFmpeg's public headers refer to these libavutil headers directly. Mark
  # them as members of the framework module so Clang can resolve the types
  # without exposing FFmpeg's private/internal headers as modular headers.
  if [[ "${lib_name}" == "libavutil" ]]; then
    ${SED} -i '/  export \*/i\
  header "channel_layout.h"\
  header "frame.h"\
  header "samplefmt.h"\
  header "log.h"\
  header "pixfmt.h"\
  header "dict.h"\
  header "dovi_meta.h"\
  header "hwcontext.h"\
  header "hwcontext_videotoolbox.h"\
  header "imgutils.h"\
  header "mastering_display_metadata.h"\
  header "opt.h"\
  header "pixdesc.h"' "${mod_dir}/module.modulemap"
  fi
}

for pair in \
  "libavcodec:avcodec.h" \
  "libavformat:avformat.h" \
  "libavutil:avutil.h" \
  "libswscale:swscale.h" \
  "libswresample:swresample.h" \
  "libavfilter:avfilter.h" \
  "libavdevice:avdevice.h"; do
  lib_name="${pair%%:*}"
  umbrella="${pair#*:}"
  xcf="${OUT_PKG_DIR}/${lib_name}.xcframework"
  if [[ -d "${xcf}" ]]; then
    for slice_fw in "${xcf}"/*/"${lib_name}.framework"; do
      if [[ -d "${slice_fw}" && -f "${slice_fw}/Headers/${umbrella}" ]]; then
        generate_modulemap "${slice_fw}" "${lib_name}" "${umbrella}"
      fi
    done
  fi
done

# Write clean local Swift Package manifest for SaltFFmpeg
cat > "${OUT_PKG_DIR}/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SaltFFmpeg",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "SaltFFmpeg",
            targets: [
                "ffmpegkit",
                "libavcodec",
                "libavdevice",
                "libavfilter",
                "libavformat",
                "libavutil",
                "libswresample",
                "libswscale"
            ]
        )
    ],
    targets: [
        .binaryTarget(name: "ffmpegkit", path: "ffmpegkit.xcframework"),
        .binaryTarget(name: "libavcodec", path: "libavcodec.xcframework"),
        .binaryTarget(name: "libavdevice", path: "libavdevice.xcframework"),
        .binaryTarget(name: "libavfilter", path: "libavfilter.xcframework"),
        .binaryTarget(name: "libavformat", path: "libavformat.xcframework"),
        .binaryTarget(name: "libavutil", path: "libavutil.xcframework"),
        .binaryTarget(name: "libswresample", path: "libswresample.xcframework"),
        .binaryTarget(name: "libswscale", path: "libswscale.xcframework")
    ]
)
EOF

# Keep notices and relinking materials beside every generated binary package.
# Release packaging should also present these documents with the distributed app.
if [[ -d "${REPO_ROOT}/Documentation/FFmpegCompliance" ]]; then
  cp -R "${REPO_ROOT}/Documentation/FFmpegCompliance" "${OUT_PKG_DIR}/Compliance"
fi

echo "=== SaltFFmpeg iOS XCFrameworks ready at ${OUT_PKG_DIR} ==="
du -sh "${OUT_PKG_DIR}"/*.xcframework

cat > "${REPO_ROOT}/LocalPackages/SaltMediaCore/Package.swift" <<'EOF'
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SaltMediaCore",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "SaltMediaCore",
            targets: ["SaltMediaCore"]
        )
    ],
    dependencies: [
        .package(path: "../SaltFFmpeg")
    ],
    targets: [
        .target(
            name: "CSaltFFmpegBridge",
            dependencies: [
                .product(name: "SaltFFmpeg", package: "SaltFFmpeg")
            ],
            path: "Sources/CSaltFFmpegBridge",
            publicHeadersPath: "include",
            cSettings: [
                .define("SALT_FFMPEG_ENABLED", to: "1")
            ],
            linkerSettings: [
                .linkedFramework("VideoToolbox"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Metal")
            ]
        ),
        .target(
            name: "SaltMediaCore",
            dependencies: [
                "CSaltFFmpegBridge",
                .product(name: "SaltFFmpeg", package: "SaltFFmpeg")
            ],
            path: "Sources/SaltMediaCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
EOF
echo "Enabled SALT_FFMPEG_ENABLED=1 in LocalPackages/SaltMediaCore/Package.swift"
