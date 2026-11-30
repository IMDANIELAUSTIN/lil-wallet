#!/usr/bin/env bash
#
# setup-dolby-daa.sh
# Detects licensed Dolby Audio for Applications (DAA) SDK v3.5.7 files placed in
# Vendor/DolbyDAA/ and toggles SALT_HAS_DOLBY_DAA_SDK for iphoneos-arm64 builds
# while keeping iphonesimulator builds green.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DAA_ROOT="${REPO_ROOT}/Vendor/DolbyDAA"
XCCONFIG="${REPO_ROOT}/Configuration/SaltMedia.xcconfig"

REQ_FILES=(
  "${DAA_ROOT}/include/dlb_decode_api.h"
  "${DAA_ROOT}/include/dlb_buffer.h"
  "${DAA_ROOT}/lib/lib_daa_ac4dec_ios_generic_float32_release.a"
)

missing=0
for f in "${REQ_FILES[@]}"; do
  if [[ ! -f "${f}" ]]; then
    echo "MISSING: ${f}"
    missing=1
  fi
done

if [[ "${missing}" -eq 0 ]]; then
  echo "All licensed Dolby DAA SDK files detected!"
  sed -i '' 's/^SALT_HAS_DOLBY_DAA_SDK\[sdk=iphoneos\*\] = .*/SALT_HAS_DOLBY_DAA_SDK[sdk=iphoneos*] = 1/' "${XCCONFIG}"
  echo "Enabled SALT_HAS_DOLBY_DAA_SDK = 1 for iphoneos (arm64) in Configuration/SaltMedia.xcconfig."
  echo "Simulator builds remain cleanly gated at 0 (Dolby DAA static archive is iphoneos-arm64 only)."
else
  sed -i '' 's/^SALT_HAS_DOLBY_DAA_SDK\[sdk=iphoneos\*\] = .*/SALT_HAS_DOLBY_DAA_SDK[sdk=iphoneos*] = 0/' "${XCCONFIG}"
  echo ""
  echo "Dolby DAA SDK is not yet installed. Salt will compile cleanly in standby mode"
  echo "(AC-4 recognition, probing, archiving, and Dolby Atmos E-AC-3 JOC remain active)."
  echo "Once your Dolby Developer account is approved, copy the 3 SDK files into Vendor/DolbyDAA/"
  echo "and re-run ./Scripts/setup-dolby-daa.sh."
fi
