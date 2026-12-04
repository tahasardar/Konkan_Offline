#!/bin/bash
# Runs deterministic UI-model regressions against the same core built by Xcode.
# Optional: KONKAN_DERIVED_DATA=/absolute/path/to/DerivedData ./Scripts/test-app-model.sh
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_root="$(cd "$script_dir/.." && pwd)"
derived_data="${KONKAN_DERIVED_DATA:-"$project_root/.build/AppModelSmoke"}"
products="$derived_data/Build/Products/Debug"
build_log="$derived_data/app-model-build.log"

mkdir -p "$derived_data"
printf 'Building Konkan for the Mac model checks…\n'
if ! xcodebuild \
    -project "$project_root/Konkan.xcodeproj" \
    -scheme Konkan \
    -configuration Debug \
    -destination 'platform=macOS' \
    -derivedDataPath "$derived_data" \
    ONLY_ACTIVE_ARCH=YES \
    CODE_SIGNING_ALLOWED=NO \
    -quiet >"$build_log" 2>&1; then
    cat "$build_log" >&2
    exit 1
fi

xcrun swiftc \
    -parse-as-library \
    -I "$products" \
    "$project_root/App/TableModel.swift" \
    "$project_root/App/GameSound.swift" \
    "$project_root/App/Theme.swift" \
    "$project_root/Tests/AppModelSmoke/PrivateGroupingSmoke.swift" \
    "$products/KonkanCore.o" \
    -o "$derived_data/model-smoke"

"$derived_data/model-smoke"
