#!/usr/bin/env bash
#
# build-avm-ios.sh
# Opt-in experimental cross-compile script for AOMedia's official open-source
# AVM (AV2 v1.0.0) reference codec library for iOS (arm64 + arm64-simulator).
#
# Default app configuration keeps SALT_HAS_AVM_CODEC=0 (Option A: pluggable adapter).
# Run `./Scripts/build-avm-ios.sh --enable` to compile & link Option B software AV2 decode/encode.
# Run `./Scripts/build-avm-ios.sh --disable` to turn it back off.
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
XCCONFIG="${REPO_ROOT}/Configuration/SaltMedia.xcconfig"
AVM_WORK="${REPO_ROOT}/.build-cache/avm"
OUT_DIR="${REPO_ROOT}/LocalPackages/SaltAVM"
AVM_REPO="${AVM_REPO:-https://gitlab.com/AOMediaCodec/avm.git}"
AVM_TAG="${AVM_TAG:-research-v13.0.0}"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
IOS_TARGET="${IOS_TARGET:-17.0}"

export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH}"

MODE="${1:---enable}"

set_avm_flag() {
  local value="$1"
  if [[ -f "${XCCONFIG}" ]]; then
    sed -i '' "s/^SALT_HAS_AVM_CODEC = .*/SALT_HAS_AVM_CODEC = ${value}/" "${XCCONFIG}"
  fi
}

if [[ "${MODE}" == "--disable" ]]; then
  set_avm_flag 0
  echo "Disabled experimental AVM AV2 codec (SALT_HAS_AVM_CODEC = 0)."
  exit 0
fi

echo "=== Salt Experimental AOMedia AV2 (AVM) iOS Builder ==="
mkdir -p "${AVM_WORK}" "${OUT_DIR}"

if [[ ! -d "${AVM_WORK}/src" ]]; then
  echo "Cloning AOMedia AVM (${AVM_REPO})..."
  git clone --depth 1 "${AVM_REPO}" "${AVM_WORK}/src"
fi

build_slice() {
  local sdk="$1"
  local arch="$2"
  local sys_name="iOS"
  local sdk_path
  sdk_path="$(xcrun --sdk "${sdk}" --show-sdk-path)"
  local build_dir="${AVM_WORK}/build-${sdk}-${arch}"
  local install_dir="${AVM_WORK}/install-${sdk}-${arch}"

  rm -rf "${build_dir}" "${install_dir}"
  mkdir -p "${build_dir}" "${install_dir}"

  cmake -S "${AVM_WORK}/src" -B "${build_dir}" -G Ninja \
    -DCMAKE_SYSTEM_NAME="${sys_name}" \
    -DCMAKE_OSX_SYSROOT="${sdk_path}" \
    -DCMAKE_OSX_ARCHITECTURES="${arch}" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="${IOS_TARGET}" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="${install_dir}" \
    -DBUILD_SHARED_LIBS=OFF \
    -DENABLE_DOCS=0 \
    -DENABLE_EXAMPLES=0 \
    -DENABLE_TESTS=0 \
    -DENABLE_TOOLS=0 \
    -DCONFIG_AV2_DECODER=1 \
    -DCONFIG_AV2_ENCODER=1 \
    -DAOM_TARGET_CPU=arm64

  ninja -C "${build_dir}" -j "${JOBS}"
  ninja -C "${build_dir}" install
}

build_slice "iphoneos" "arm64"
build_slice "iphonesimulator" "arm64"

rm -rf "${OUT_DIR}/libaom_avm.xcframework"
xcodebuild -create-xcframework \
  -library "${AVM_WORK}/install-iphoneos-arm64/lib/libaom.a" \
  -headers "${AVM_WORK}/install-iphoneos-arm64/include" \
  -library "${AVM_WORK}/install-iphonesimulator-arm64/lib/libaom.a" \
  -headers "${AVM_WORK}/install-iphonesimulator-arm64/include" \
  -output "${OUT_DIR}/libaom_avm.xcframework"

set_avm_flag 1
echo "=== Built ${OUT_DIR}/libaom_avm.xcframework and enabled SALT_HAS_AVM_CODEC = 1 ==="
