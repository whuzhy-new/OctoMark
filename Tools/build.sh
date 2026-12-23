#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version="${2:-1.1.0}"
variant="${1:-dist/$version}"
bin=.build/native
mkdir -p "$bin" .build/modules
localSwift=.build/SwiftToolchain/swift-6.2.3-RELEASE-osx-package.pkg/Payload/usr/bin/swiftc
if [[ -x "$localSwift" ]]; then SWIFT="${SWIFTC:-$localSwift}"; else SWIFT="${SWIFTC:-$(xcrun -f swiftc)}"; fi
sdk="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
sources=(Sources/*.swift)
options=(-Onone)
if [[ "$variant" == "qa" ]]; then
  sources+=(Tests/QA.swift Tests/Capture.swift Tests/Integration.swift)
  options+=(-D OCTOMARK_QA)
else
  options=(-O)
fi
"$SWIFT" -sdk "$sdk" -module-cache-path .build/modules -target "$(uname -m)-apple-macos26.0" -swift-version 5 -parse-as-library -whole-module-optimization -num-threads 6 "${options[@]}" "${sources[@]}" -o "$bin/OctoMark-$(basename "$variant")"
bash Tools/package.sh "$variant" "$bin/OctoMark-$(basename "$variant")" "$version"
