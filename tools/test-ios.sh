#!/bin/bash
# Run the same simulator suite locally and in GitHub Actions.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

log_step() {
    printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"
}

if [[ -z "${DEVELOPER_DIR:-}" ]]; then
    DEVELOPER_DIR="$(xcode-select -p)"
    if [[ "$DEVELOPER_DIR" == */CommandLineTools && -d /Applications/Xcode.app/Contents/Developer ]]; then
        DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    fi
fi
export DEVELOPER_DIR
# Also make simctl available to Xcode's diagnostic collection subprocesses.
export PATH="$DEVELOPER_DIR/usr/bin:$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

# The upstream iOS binary lacks a Simulator slice; prepare the pinned source build.
log_step "Preparing llama.cpp simulator artifact"
bash tools/prepare-llama-simulator.sh

results_dir="$repo_root/build/test-results/$(date -u +%Y%m%dT%H%M%SZ)-$$"
screenshots_dir="$repo_root/build/test-results/screenshots"
xcresult_path="$repo_root/build/test-results/EudesTests.xcresult"
derived_data_path="${EUDES_DERIVED_DATA_PATH:-$repo_root/build/DerivedData}"
rm -rf "$screenshots_dir" "$xcresult_path"
mkdir -p "$results_dir" "$screenshots_dir"
{
    xcodebuild -version
    printf 'Developer directory: %s\n' "$DEVELOPER_DIR"
    printf 'Simulator SDK: '
    xcrun --sdk iphonesimulator --show-sdk-version
    printf 'Revision: '
    git rev-parse HEAD
    printf 'Runner image: %s (%s)\n' "${ImageOS:-local}" "${ImageVersion:-local}"
    printf 'llama.cpp slices: %s\n' "${LLAMA_BUILD_SLICES:-all}"
} | tee "$results_dir/environment.log"

xcode_version="$(xcodebuild -version | awk '/^Xcode / { print $2 }')"
if [[ "${xcode_version%%.*}" -lt 27 ]]; then
    printf 'Xcode 27 or later is required (found %s).\n' "$xcode_version" >&2
    exit 1
fi

xcrun simctl list devices available --json > "$results_dir/simulators.json"
python3 - "$results_dir/simulators.json" "${EUDES_SIMULATOR_ID:-}" > "$results_dir/destination.txt" <<'PY'
import json
import re
import sys

with open(sys.argv[1]) as source:
    devices = json.load(source)["devices"]
requested = sys.argv[2]
candidates = []
for runtime, entries in devices.items():
    match = re.search(r"\.iOS-(\d+)-(\d+)(?:-(\d+))?$", runtime)
    if not match:
        continue
    version = tuple(int(part or 0) for part in match.groups())
    if version[0] < 27:
        continue
    for device in entries:
        if not device.get("isAvailable") or "iPhone" not in device["name"]:
            continue
        if requested and device["udid"] != requested:
            continue
        candidates.append((version, device["state"] == "Booted", device["udid"], device))
if not candidates:
    raise SystemExit("No available iPhone simulator with iOS 27 or later matches the requested destination.")
device = max(candidates, key=lambda candidate: candidate[:3])[3]
print(device["udid"], device["state"])
print(f'Simulator: {device["name"]} ({device["udid"]})', file=sys.stderr)
PY

read -r simulator_id simulator_state < "$results_dir/destination.txt"
printf '%s\n' "$simulator_id" > "$repo_root/build/test-results/simulator-id.txt"

cleanup() {
    if [[ "${CI:-}" == "true" && "${EUDES_KEEP_SIMULATOR_BOOTED:-0}" != "1" && -n "${simulator_id:-}" ]]; then
        xcrun simctl shutdown "$simulator_id" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

# Boot the simulator asynchronously so it overlaps with compilation.
boot_pid=""
if [[ "$simulator_state" != Booted ]]; then
    log_step "Booting simulator $simulator_id in background"
    xcrun simctl boot "$simulator_id" >/dev/null 2>&1 &
    boot_pid=$!
fi

# Build against a generic simulator destination so xcodebuild starts compiling
# immediately without waiting for CoreSimulator/DVTiPhoneSimulator initialization.
# Disable debug dylibs, SwiftUI previews, and index store generation in CI.
build_extra_flags=()
if [[ "${CI:-}" == "true" ]]; then
    build_extra_flags+=(
        ENABLE_DEBUG_DYLIB=NO
        ENABLE_PREVIEWS=NO
        COMPILER_INDEX_STORE_ENABLE=NO
    )
fi

log_step "Building for testing (generic/platform=iOS Simulator, arch=$(uname -m))"
xcodebuild \
    -packageAuthorizationProvider netrc \
    -project ios/Eudes.xcodeproj \
    -scheme Eudes \
    -configuration Debug \
    -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$derived_data_path" \
    ARCHS="$(uname -m)" \
    ONLY_ACTIVE_ARCH=YES \
    CODE_SIGNING_ALLOWED=YES \
    CODE_SIGN_IDENTITY=- \
    "${build_extra_flags[@]}" \
    build-for-testing 2>&1 | tee "$results_dir/xcodebuild-build.log"

if [[ -n "$boot_pid" ]]; then
    wait "$boot_pid" || true
fi

# Only run bootstatus if the simulator is not already reported as Booted.
current_state="$(xcrun simctl list devices | awk -v id="$simulator_id" 'index($0, id) { if (index($0, "(Booted)")) print "Booted"; else print "Other"; exit }')"
if [[ "$current_state" != "Booted" ]]; then
    log_step "Waiting for simulator $simulator_id to finish booting"
    xcrun simctl bootstatus "$simulator_id" -b
else
    log_step "Simulator $simulator_id already booted"
fi

# Ad-hoc signing lets the test host exercise Keychain on the simulator.
# It does not require an Apple account, certificate, or provisioning profile.
log_step "Running XCTest suite (test-without-building)"
TEST_RUNNER_EUDES_SCREENSHOT_DIR="$screenshots_dir" \
xcodebuild \
    -packageAuthorizationProvider netrc \
    -project ios/Eudes.xcodeproj \
    -scheme Eudes \
    -configuration Debug \
    -destination "platform=iOS Simulator,id=$simulator_id" \
    -destination-timeout 120 \
    -derivedDataPath "$derived_data_path" \
    -parallel-testing-enabled NO \
    -resultBundlePath "$xcresult_path" \
    test-without-building 2>&1 | tee "$results_dir/xcodebuild-test.log"

log_step "Tests passed. Results: $results_dir"
