#!/bin/bash
# macOS-only probe of the real table, classic assets, shuffle, and deal.
# Callback delivery is NOT rendered/presented FPS. See --help for capture options.
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: ./Scripts/benchmark-deal.sh [--trace]

Builds Konkan in Debug, then opens a dedicated 1180 × 850 four-player probe window.
Run on a 2x Retina display for the reference setup; the JSON records the actual scale.
The probe uses its own local.konkan.deal-frame-probe settings domain and bypasses
the splash/menu and sound. It warms for 2s, records 2s idle, deals, then records 2s idle.

The JSON measures main-runloop display-link CALLBACK DELIVERY, NOT presented FPS.
--trace (or KONKAN_BENCH_TRACE=1) also records a 17s Animation Hitches trace.
Use that trace to inspect presentation and hitches; callbacks alone cannot prove FPS.

Artifacts: .build/deal-benchmark/ (isolated DerivedData, probe app, timestamped reports).

Optional environment:
  KONKAN_BENCH_DIR             Artifact directory (default .build/deal-benchmark).
  KONKAN_BENCH_CONFIGURATION   Debug (default) or Release.
  KONKAN_BENCH_PRODUCTS        Reuse built KonkanCore.o and KonkanCore.swiftmodule here.
  KONKAN_BENCH_RESOURCE_APP    Reuse this Konkan.app's Contents/Resources.
                              Either reuse override skips xcodebuild; provide both,
                              or keep Konkan.app inside the products directory.
  KONKAN_BENCH_PLAYERS         Players, clamped to 2–4 (default 4).
  KONKAN_BENCH_WIDTH/HEIGHT    Requested content size (default 1180/850).
  KONKAN_BENCH_OUTPUT          JSON path (default timestamped run/callbacks.json).

Close other demanding apps and avoid building during a capture. Keep the probe
visible, use the same display/window/configuration, and compare repeated runs.
HELP
}

trace="${KONKAN_BENCH_TRACE:-0}"
while (($#)); do
    case "$1" in
        --trace) trace=1 ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

if [[ "$(uname -s)" != Darwin ]]; then
    printf 'The deal performance probe requires macOS and Xcode.\n' >&2
    exit 1
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd "$script_dir/.." && pwd)"
artifacts="${KONKAN_BENCH_DIR:-$project_root/.build/deal-benchmark}"
mkdir -p "$artifacts"
artifacts="$(cd "$artifacts" && pwd)"
configuration="${KONKAN_BENCH_CONFIGURATION:-Debug}"
case "$configuration" in
    Debug) optimization=-Onone ;;
    Release) optimization=-O ;;
    *) printf 'KONKAN_BENCH_CONFIGURATION must be Debug or Release.\n' >&2; exit 2 ;;
esac

derived_data="$artifacts/DerivedData"
default_products="$derived_data/Build/Products/$configuration"
products="${KONKAN_BENCH_PRODUCTS:-$default_products}"
resource_app="${KONKAN_BENCH_RESOURCE_APP:-$products/Konkan.app}"
build_log="$artifacts/app-build.log"

if [[ -z "${KONKAN_BENCH_PRODUCTS:-}" && -z "${KONKAN_BENCH_RESOURCE_APP:-}" ]]; then
    printf 'Building Konkan (%s) in isolated benchmark DerivedData…\n' "$configuration"
    if ! xcodebuild -project "$project_root/Konkan.xcodeproj" -scheme Konkan \
        -configuration "$configuration" -destination 'platform=macOS' \
        -derivedDataPath "$derived_data" ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO \
        -quiet build >"$build_log" 2>&1; then
        cat "$build_log" >&2
        exit 1
    fi
else
    printf 'Reusing existing core products and app resources; xcodebuild skipped.\n'
fi

if [[ ! -f "$products/KonkanCore.o" || ! -d "$products/KonkanCore.swiftmodule" ]]; then
    printf 'Missing KonkanCore.o or module in %s\n' "$products" >&2
    printf 'Build normally, or point KONKAN_BENCH_PRODUCTS at matching Mac products.\n' >&2
    exit 1
fi
if [[ ! -d "$resource_app/Contents/Resources" ]]; then
    printf 'Missing app resources: %s/Contents/Resources\n' "$resource_app" >&2
    printf 'Set KONKAN_BENCH_RESOURCE_APP to the corresponding built Konkan.app.\n' >&2
    exit 1
fi

probe_app="$artifacts/DealFrameProbe.app"
probe_executable="$probe_app/Contents/MacOS/DealFrameProbe"
mkdir -p "$probe_app/Contents/MacOS" "$probe_app/Contents/Resources"
cp -R "$resource_app/Contents/Resources/." "$probe_app/Contents/Resources/"
cat > "$probe_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DealFrameProbe</string>
<key>CFBundleIdentifier</key><string>local.konkan.deal-frame-probe</string>
<key>CFBundleName</key><string>DealFrameProbe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

printf 'Compiling the real table into the dedicated probe app…\n'
xcrun swiftc -parse-as-library -g "$optimization" -I "$products" \
    "$project_root/App/TableModel.swift" "$project_root/App/GameSound.swift" \
    "$project_root/App/Theme.swift" "$project_root/App/ClassicCardView.swift" \
    "$project_root/App/PrintedClassicFace.swift" "$project_root/App/DealerDeckView.swift" \
    "$project_root/App/GameTableView.swift" "$script_dir/Performance/DealFrameProbe.swift" \
    "$products/KonkanCore.o" -o "$probe_executable"
codesign --force --sign - "$probe_app" >/dev/null

run_dir="$artifacts/run-$(date -u +%Y%m%dT%H%M%SZ)-$$"
mkdir -p "$run_dir"
output="${KONKAN_BENCH_OUTPUT:-$run_dir/callbacks.json}"
case "$output" in /*) ;; *) output="$PWD/$output" ;; esac
mkdir -p "$(dirname "$output")"
players="${KONKAN_BENCH_PLAYERS:-4}"
width="${KONKAN_BENCH_WIDTH:-1180}"
height="${KONKAN_BENCH_HEIGHT:-850}"
printf '\nRecording callback delivery, NOT rendered/presented FPS. Keep this window visible.\n'

if [[ "$trace" == 1 ]]; then
    trace_path="$run_dir/animation-hitches.trace"
    xcrun xctrace record --template 'Animation Hitches' --time-limit 17s \
        --output "$trace_path" --target-stdout "$run_dir/probe.log" \
        --env "KONKAN_BENCH_OUTPUT=$output" --env "KONKAN_BENCH_PLAYERS=$players" \
        --env "KONKAN_BENCH_WIDTH=$width" --env "KONKAN_BENCH_HEIGHT=$height" \
        --launch -- "$probe_executable"
    printf 'Animation Hitches trace: %s\n' "$trace_path"
else
    KONKAN_BENCH_OUTPUT="$output" KONKAN_BENCH_PLAYERS="$players" \
        KONKAN_BENCH_WIDTH="$width" KONKAN_BENCH_HEIGHT="$height" \
        "$probe_executable" >"$run_dir/probe.log" 2>&1
fi

if [[ -f "$output" ]]; then
    printf 'Callback JSON: %s\n' "$output"
else
    printf 'No callback JSON was written; inspect the probe log and capture duration.\n' >&2
fi
printf 'Probe log: %s\n' "$run_dir/probe.log"
