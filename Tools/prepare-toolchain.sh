#!/bin/bash
# Optional fallback for machines with the macOS 26.2 SDK and an older swiftc.
# Only unpack the official compiler under .build. Never run the package installer.
set -euo pipefail
cd "$(dirname "$0")/.."
version=6.2.3
folder=".build/SwiftToolchain"
bin="swift-$version-RELEASE-osx-package.pkg/Payload/usr/bin/swiftc"
if [[ -x "$folder/$bin" ]]; then "$folder/$bin" --version; exit 0; fi
if [[ -e "$folder" ]]; then echo "$folder 已存在，请检查其中的编译器。"; exit 1; fi
sdk="$(xcrun --sdk macosx --show-sdk-version)"
if (( ${sdk%%.*} < 26 )); then echo '请先安装带 macOS 26 SDK 的 Xcode 或命令行工具。'; exit 1; fi
mkdir -p .build
staging="$(mktemp -d .build/SwiftDownload.XXXXXX)"
trap 'rm -rf "$staging"' EXIT
url="https://download.swift.org/swift-$version-release/xcode/swift-$version-RELEASE/swift-$version-RELEASE-osx.pkg"
echo "将在项目内下载并展开 Swift ${version}，预计临时占用 8 GB。"
curl --proto '=https' --proto-redir '=https' --location --retry 2 --fail --output "$staging/Swift.pkg" "$url"
LC_ALL=C pkgutil --check-signature "$staging/Swift.pkg" | tee "$staging/signature.txt"
grep -Fq 'Developer ID Installer: Swift Open Source' "$staging/signature.txt" || {
    echo "无法确认 Swift Open Source 签名，已停止。"; exit 1
}
pkgutil --expand-full "$staging/Swift.pkg" "$staging/compiler"
"$staging/compiler/$bin" --version
mv "$staging/compiler" "$folder"
echo "已准备好此项目使用的编译器。"
