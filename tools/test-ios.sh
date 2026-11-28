#!/bin/bash
# Run the same simulator suite locally and in GitHub Actions.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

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
bash tools/prepare-llama-simulator.sh

# Les journaux restent horodatés pour conserver l'historique entre les runs.
# Le bundle de résultats, lui, est écrit à un chemin fixe : un chemin horodaté
# change à chaque exécution et peut invalider la description du build, donc la
# compilation incrémentale, même avec un DerivedData restauré.
timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
results_dir="$repo_root/build/test-results/$timestamp-$$"
result_bundle="$repo_root/build/test-results/EudesTests.xcresult"
mkdir -p "$results_dir"
rm -rf "$result_bundle"
{
    xcodebuild -version
    printf 'Developer directory: %s\n' "$DEVELOPER_DIR"
    printf 'Simulator SDK: '
    xcrun --sdk iphonesimulator --show-sdk-version
    printf 'Revision: '
    git rev-parse HEAD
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
if [[ "$simulator_state" != Booted ]]; then
    xcrun simctl boot "$simulator_id"
fi
xcrun simctl bootstatus "$simulator_id" -b

# Diagnostic du cache : un DerivedData restauré mais dépourvu de ses produits
# compilés explique un build complet malgré un cache de taille modeste.
derived_data_path="${EUDES_DERIVED_DATA_PATH:-$repo_root/build/DerivedData}"
{
    printf 'Début de xcodebuild : %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'DerivedData : %s\n' "$derived_data_path"
    if [[ -d "$derived_data_path" ]]; then
        du -sh "$derived_data_path" || true
        if [[ -d "$derived_data_path/Build" ]]; then
            printf 'Entrées de %s/Build :\n' "$derived_data_path"
            du -sh "$derived_data_path"/Build/* 2>/dev/null || true
            printf 'Arborescence de Build (profondeur 3) :\n'
            find "$derived_data_path/Build" -mindepth 1 -maxdepth 3 -print | sort
            printf 'Produits compilés :\n'
            if [[ -d "$derived_data_path/Build/Products" ]]; then
                find "$derived_data_path/Build/Products" -mindepth 1 -maxdepth 2 -print | sort
            else
                printf 'Répertoire Build/Products absent\n'
            fi
        else
            printf 'Répertoire Build absent\n'
        fi
    else
        printf 'DerivedData absent : aucun cache restauré.\n'
    fi
} | tee "$results_dir/cache.log"

# Ad-hoc signing lets the test host exercise Keychain on the simulator.
# It does not require an Apple account, certificate, or provisioning profile.
build_started=$SECONDS
xcodebuild_status=0
xcodebuild \
    -packageAuthorizationProvider netrc \
    -project ios/Eudes.xcodeproj \
    -scheme Eudes \
    -configuration Debug \
    -destination "platform=iOS Simulator,id=$simulator_id" \
    -destination-timeout 120 \
    -derivedDataPath "$derived_data_path" \
    -parallel-testing-enabled NO \
    -resultBundlePath "$result_bundle" \
    CODE_SIGNING_ALLOWED=YES \
    CODE_SIGN_IDENTITY=- \
    test 2>&1 | python3 -u -c '
import sys
import time

started = time.monotonic()
for line in sys.stdin:
    elapsed = int(time.monotonic() - started)
    stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    sys.stdout.write(f"[{stamp} +{elapsed:4d}s] {line}")
    sys.stdout.flush()
' | tee "$results_dir/xcodebuild.log" || xcodebuild_status=$?
build_seconds=$((SECONDS - build_started))
{
    printf 'Fin de xcodebuild : %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'Durée de xcodebuild : %d s\n' "$build_seconds"
    printf 'Code de sortie : %d\n' "$xcodebuild_status"
} | tee -a "$results_dir/cache.log"

if [[ "$xcodebuild_status" -ne 0 ]]; then
    printf 'xcodebuild a échoué. Résultats : %s\n' "$results_dir" >&2
    exit "$xcodebuild_status"
fi

printf '\nTests passed. Results: %s\n' "$results_dir"
printf 'Result bundle: %s\n' "$result_bundle"

