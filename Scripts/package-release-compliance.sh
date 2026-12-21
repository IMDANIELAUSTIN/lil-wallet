#!/usr/bin/env bash
#
# package-release-compliance.sh
# Prepares LGPL v2.1+/v3.0 corresponding source archives, upstream mirror downloads
# (optional), binary LGPL verification, relinking docs, manifest, and SHA-256 sums
# to publish alongside every Salt binary release.
#
# This script supports compliance workflows and is not a substitute for
# jurisdiction-specific legal review.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${REPO_ROOT}"

TAG=""
OUT_DIR=""
FETCH_UPSTREAM=0
ARCHIVE_PATH=""
ALLOW_DIRTY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag)
      TAG="${2:-}"
      shift 2
      ;;
    --output-dir)
      OUT_DIR="${2:-}"
      shift 2
      ;;
    --fetch-upstream)
      FETCH_UPSTREAM=1
      shift
      ;;
    --archive-path)
      ARCHIVE_PATH="${2:-}"
      shift 2
      ;;
    --allow-dirty)
      ALLOW_DIRTY=1
      shift
      ;;
    -h|--help)
      cat <<'EOF'
Usage: Scripts/package-release-compliance.sh [options]
  --tag <version>            Release tag (default: git describe --tags --always)
  --output-dir <dir>         Output directory (default: dist/release-compliance-<tag>)
  --fetch-upstream           Download FFmpeg 9.0.2 and FFmpegKitNext 9.0.2 source archives
  --archive-path <xcarchive> Verify FFmpegCompliance bundle inside a built .xcarchive
  --allow-dirty              Allow packaging from a dirty working tree (testing only)
EOF
      exit 0
      ;;
    *)
      echo "ERROR: Unknown option '$1'" >&2
      exit 1
      ;;
  esac
done

GIT_SHA="$(git rev-parse HEAD 2>/dev/null || echo 'uncommitted')"
SHORT_SHA="$(git rev-parse --short HEAD 2>/dev/null || echo 'local')"
if [[ -z "${TAG}" ]]; then
  TAG="$(git describe --tags --always 2>/dev/null || echo 'v1.0.0')"
fi
if [[ -z "${OUT_DIR}" ]]; then
  OUT_DIR="${REPO_ROOT}/dist/release-compliance-${TAG}"
fi

DIRTY_STATUS="$(git status --porcelain 2>/dev/null || true)"
IS_DIRTY=false
if [[ -n "${DIRTY_STATUS}" ]]; then
  IS_DIRTY=true
  if [[ "${ALLOW_DIRTY}" -ne 1 ]]; then
    echo "ERROR: Working tree has uncommitted changes. Commit and tag your release revision first, or pass --allow-dirty for local testing." >&2
    exit 1
  fi
fi

# 1. Automated LGPL Verification Gate on compiled SaltFFmpeg binaries
echo "=== Verifying FFmpeg LGPL build configuration ==="
CONFIGURE_LINE=""
for slice_bin in \
  "${REPO_ROOT}/LocalPackages/SaltFFmpeg/libavutil.xcframework/ios-arm64/libavutil.framework/libavutil" \
  "${REPO_ROOT}/LocalPackages/SaltFFmpeg/libavutil.xcframework/ios-arm64-simulator/libavutil.framework/libavutil"; do
  if [[ -f "${slice_bin}" ]]; then
    BIN_STRINGS="$(strings "${slice_bin}")"
    if ! echo "${BIN_STRINGS}" | grep -q "9\.0\.2"; then
      echo "ERROR: Expected FFmpeg 9.0.2 version string not found in ${slice_bin}" >&2
      exit 1
    fi
    if ! echo "${BIN_STRINGS}" | grep -q -- "--enable-version3"; then
      echo "ERROR: Expected --enable-version3 not found in ${slice_bin}" >&2
      exit 1
    fi
    if ! echo "${BIN_STRINGS}" | grep -q -- "--enable-shared"; then
      echo "ERROR: Expected --enable-shared not found in ${slice_bin}" >&2
      exit 1
    fi
    if echo "${BIN_STRINGS}" | grep -qE -- "--enable-gpl|--enable-nonfree"; then
      echo "ERROR: Disallowed --enable-gpl or --enable-nonfree flag detected in ${slice_bin}" >&2
      exit 1
    fi
    if [[ -z "${CONFIGURE_LINE}" ]]; then
      CONFIGURE_LINE="$(echo "${BIN_STRINGS}" | grep -- "--enable-version3" | head -n 1 || true)"
    fi
    echo "  Verified LGPL-compatible slice: ${slice_bin#${REPO_ROOT}/}"
  fi
done

# 2. Verify required Documentation/FFmpegCompliance artifacts
COMPLIANCE_DIR="${REPO_ROOT}/Documentation/FFmpegCompliance"
REQUIRED_FILES=(
  "NOTICE.md"
  "BUILD-AND-SOURCE.md"
  "RELINKING.md"
  "RELEASE-CHECKLIST.md"
  "Licenses/FFmpeg-LGPL-2.1.txt"
  "Licenses/FFmpeg-LGPL-3.0.txt"
  "Licenses/FFmpegKitNext-LGPL-3.0.txt"
  "Licenses/GPL-3.0.txt"
)
for rel_file in "${REQUIRED_FILES[@]}"; do
  if [[ ! -s "${COMPLIANCE_DIR}/${rel_file}" ]]; then
    echo "ERROR: Missing or empty compliance file: Documentation/FFmpegCompliance/${rel_file}" >&2
    exit 1
  fi
done

# 3. Optional .xcarchive bundle check
if [[ -n "${ARCHIVE_PATH}" ]]; then
  APP_COMPLIANCE="${ARCHIVE_PATH}/Products/Applications/Salt.app/FFmpegCompliance"
  if [[ ! -s "${APP_COMPLIANCE}/NOTICE.md" || ! -s "${APP_COMPLIANCE}/Licenses/FFmpeg-LGPL-3.0.txt" ]]; then
    echo "ERROR: Salt.xcarchive is missing bundled FFmpegCompliance notices at ${APP_COMPLIANCE}" >&2
    exit 1
  fi
  echo "  Verified bundled FFmpegCompliance inside archive: ${ARCHIVE_PATH}"
fi

# 4. Prepare output directory & copy compliance documentation
rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}"
cp -R "${COMPLIANCE_DIR}" "${OUT_DIR}/FFmpegCompliance"

# 5. Package matching Salt corresponding source / relinkable materials
if [[ "${IS_DIRTY}" == "false" ]]; then
  SOURCE_TAR="salt-corresponding-source-${TAG}-${SHORT_SHA}.tar.gz"
  git archive --format=tar.gz --prefix="salt-${TAG}/" -o "${OUT_DIR}/${SOURCE_TAR}" HEAD
else
  SOURCE_TAR="salt-corresponding-source-${TAG}-${SHORT_SHA}-dirty.tar.gz"
  TAR_ITEMS=()
  for candidate in \
    Salt.xcodeproj \
    main \
    LocalPackages/SaltMediaCore \
    LocalPackages/SaltFFmpeg/Package.swift \
    LocalPackages/SaltFFmpeg/Compliance \
    Configuration \
    Scripts \
    Documentation/FFmpegCompliance \
    SaltTests \
    README.md \
    SPM_AND_BACKEND_SETUP.md; do
    if [[ -e "${candidate}" ]]; then
      TAR_ITEMS+=("${candidate}")
    fi
  done
  tar -czf "${OUT_DIR}/${SOURCE_TAR}" \
    --exclude='.DS_Store' \
    --exclude='.build-cache' \
    --exclude='*.xcframework' \
    --exclude='node_modules' \
    --exclude='.swiftpm' \
    "${TAR_ITEMS[@]}"
fi
echo "  Created source archive: ${OUT_DIR}/${SOURCE_TAR}"

# 6. Optional upstream FFmpeg & FFmpegKitNext mirror download
FFMPEG_UPSTREAM_URL="https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz"
FFMPEGKIT_UPSTREAM_URL="https://github.com/arthenica/ffmpeg-kit-next/archive/refs/tags/v9.0.2.tar.gz"
if [[ "${FETCH_UPSTREAM}" -eq 1 ]]; then
  mkdir -p "${OUT_DIR}/upstream-sources"
  echo "  Downloading upstream FFmpeg 9.0.2 source archive..."
  curl -fsSL "${FFMPEG_UPSTREAM_URL}" -o "${OUT_DIR}/upstream-sources/ffmpeg-9.0.2.tar.xz"
  echo "  Downloading upstream FFmpegKitNext v9.0.2 source archive..."
  curl -fsSL "${FFMPEGKIT_UPSTREAM_URL}" -o "${OUT_DIR}/upstream-sources/ffmpeg-kit-next-v9.0.2.tar.gz"
fi

# 7. Write RELEASE-MANIFEST.json & RELEASE-NOTES-FFMPEG.md
UTC_NOW="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
XCODE_VER="$(xcodebuild -version 2>/dev/null | tr '\n' ' ' | sed 's/ *$//' || echo 'unknown')"
SWIFT_VER="$(swift --version 2>/dev/null | head -n 1 || echo 'unknown')"

python3 - <<PYEOF > "${OUT_DIR}/RELEASE-MANIFEST.json"
import json
manifest = {
    "tag": "${TAG}",
    "gitCommit": "${GIT_SHA}",
    "gitShortCommit": "${SHORT_SHA}",
    "workingTreeDirty": (${IS_DIRTY} if "${IS_DIRTY}" in ("True", "False") else ("${IS_DIRTY}" == "true")),
    "generatedAtUTC": "${UTC_NOW}",
    "xcode": "${XCODE_VER}",
    "swift": "${SWIFT_VER}",
    "correspondingSourceArchive": "${SOURCE_TAR}",
    "ffmpegVersion": "9.0.2",
    "ffmpegKitNextVersion": "9.0.2",
    "lgplConfiguration": {
        "gplEnabled": False,
        "nonfreeEnabled": False,
        "version3Enabled": True,
        "configureFlags": """${CONFIGURE_LINE}"""
    },
    "upstreamSources": {
        "ffmpeg": "${FFMPEG_UPSTREAM_URL}",
        "ffmpegKitNext": "${FFMPEGKIT_UPSTREAM_URL}",
        "ffmpegComplianceChecklist": "https://ffmpeg.org/legal.html"
    },
    "disclaimer": "This implementation supports compliance but is not a substitute for jurisdiction-specific legal review."
}
print(json.dumps(manifest, indent=2))
PYEOF

cat > "${OUT_DIR}/RELEASE-NOTES-FFMPEG.md" <<EOF
# Salt ${TAG} — FFmpeg & Open-Source Source Availability

This release of **Salt** bundles **FFmpeg 9.0.2** (LGPL v2.1 or later) and **FFmpegKitNext 9.0.2** (LGPL v3.0) as dynamic XCFrameworks (`CONFIG_GPL=0`, `CONFIG_NONFREE=0`, `CONFIG_VERSION3=1`).

- **Matching Salt Corresponding Source / Relinking Archive:** \`${SOURCE_TAR}\` (commit \`${GIT_SHA}\`)
- **FFmpeg 9.0.2 Upstream Source:** ${FFMPEG_UPSTREAM_URL}
- **FFmpegKitNext 9.0.2 Upstream Source:** ${FFMPEGKIT_UPSTREAM_URL}
- **Relinking Instructions & Notices:** See \`FFmpegCompliance/RELINKING.md\`, \`FFmpegCompliance/BUILD-AND-SOURCE.md\`, and \`FFmpegCompliance/NOTICE.md\`
- **Official FFmpeg Compliance Checklist:** https://ffmpeg.org/legal.html

Salt does not prohibit reverse engineering when needed to debug modifications to LGPL-covered libraries.

> This implementation supports compliance but is not a substitute for jurisdiction-specific legal review.
EOF

# 8. Generate SHA-256 checksums
(
  cd "${OUT_DIR}"
  find . -type f ! -name "SHA256SUMS.txt" | sort | xargs shasum -a 256 > SHA256SUMS.txt
)

echo "=== Release compliance package ready at ${OUT_DIR} ==="
