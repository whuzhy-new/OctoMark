#!/bin/bash
# Standalone, first install only. Keep this file usable without cloning the repo.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077

readonly releases=https://github.com/whuzhy-new/OctoMark/releases
readonly public_key='WzLSAP/JZb4kqruoFpfIdQc/hjcfdsO1JNIFTmfIdtQ='
# Digest of the verified SHA256SUMS for Macs without a Swift toolchain.
readonly pinned_sums=567f1dba4041d0ae9c25cef646db9241c011f83269d1ecad78098c8e63af10e6

fail() { printf '安装已停止。%s\n' "$*" >&2; exit 1; }
usage() {
    echo '用法：bash install.sh [--verify-only | --no-open]'
    echo '默认安装到 ~/Applications，只移除已验证的 OctoMark.app 的下载隔离标记，然后打开应用。'
    echo '--verify-only  只下载并验证，不安装、不更改隔离标记。'
    echo '--no-open      安装完成后不启动应用。'
}

[[ $# -le 1 ]] || { usage; exit 2; }
mode="${1:-install}"
case "$mode" in
    install|--verify-only|--no-open) ;;
    --help|-h) usage; exit 0 ;;
    *) usage; exit 2 ;;
esac
[[ $EUID -ne 0 && "$HOME" == /* && "$HOME" != / ]] || fail '请使用普通用户运行，不要使用 sudo。'
[[ "$(uname -s)" == Darwin && "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]] ||
    fail '需要搭载 Apple 芯片的 Mac。'
os=$(sw_vers -productVersion)
[[ ${os%%.*} -ge 26 ]] || fail '需要 macOS 26 或更高版本。'

apps="$HOME/Applications"
destination="$apps/OctoMark.app"
check_destination() {
    for existing in "$destination" /Applications/OctoMark.app; do
        if [[ -e "$existing" || -L "$existing" ]]; then
            if [[ -L "$existing" || ! -d "$existing" ]]; then
                fail "已有同名文件或符号链接，已保留 $existing"
            fi
            echo "发现已有应用，已保留 $existing"
            echo '请使用应用内的「检查更新…」。1.1.0 及更早版本需手动升级。'
            exit 0
        fi
    done
}
if [[ "$mode" == --verify-only ]]; then
    parent=${TMPDIR:-/tmp}
else
    check_destination
    mkdir -p "$apps"
    parent=$apps
fi
work=$(mktemp -d "$parent/.octomark-install.XXXXXXXX")
readonly work
trap 'rm -r "$work" </dev/null' EXIT
trap 'exit 1' INT TERM HUP

fetch() {
    curl -q --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --connect-timeout 15 --max-time 180 --retry 2 --max-filesize "$3" \
        --output "$work/$2" "$1" || fail "无法从 GitHub 下载 $2。"
}
digest() { shasum -a 256 < "$1" | awk '{print $1}'; }

echo '正在获取 OctoMark 最新正式版…'
fetch "$releases/latest/download/SHA256SUMS" SHA256SUMS 16384
# Resolve the release once. Never let a downloaded checksum file choose a path.
archive=$(awk '$2 ~ /^OctoMark-[0-9]+\.[0-9]+\.[0-9]+-macos-arm64\.zip$/ {print $2}' "$work/SHA256SUMS")
[[ "$archive" =~ ^OctoMark-([0-9]+\.[0-9]+\.[0-9]+)-macos-arm64\.zip$ ]] || fail '无法确定正式版版本号。'
version=${BASH_REMATCH[1]}
base="$releases/download/v$version"
fetch "$base/appcast.xml" appcast.xml 1048576
fetch "$base/$archive" "$archive" 134217728
for name in appcast.xml "$archive"; do
    expected=$(awk -v name="$name" 'NF==2 && $2==name {print $1}' "$work/SHA256SUMS")
    [[ "$expected" == "$(digest "$work/$name")" ]] || fail "$name 的 SHA-256 校验失败。"
done

# Authenticate both payloads against the pinned publisher key, independently
# of the checksums downloaded from GitHub. Never fall back on a bad signature.
if xcode-select -p >/dev/null 2>&1 && xcrun --find swift >/dev/null 2>&1; then
    swift - "$public_key" "$work/appcast.xml" "$work/$archive" "$base/$archive" "$version" <<'SWIFT'
import Foundation
import CryptoKit

func require(_ condition: Bool) {
    if !condition {
        FileHandle.standardError.write(Data("更新清单或安装包签名校验失败，已停止安装。\n".utf8))
        exit(1)
    }
}
func verify() throws {
    let args = CommandLine.arguments
    let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded:args[1])!)
    let feed = try Data(contentsOf:URL(fileURLWithPath:args[2]))
    // Sparkle signs the exact XML bytes before the trailing signature comment.
    let marker = Data("<!-- sparkle-signatures:\n".utf8)
    guard let boundary = feed.range(of:marker,options:.backwards) else { require(false); return }
    let xml = feed.prefix(upTo:boundary.lowerBound)
    let lines = String(decoding:feed[boundary.upperBound...],as:UTF8.self).split(separator:"\n")
    require(lines.count == 3 && lines[0].hasPrefix("edSignature: ") &&
            lines[1] == "length: \(xml.count)" && lines[2] == "-->")
    let signature = Data(base64Encoded:String(lines[0].dropFirst("edSignature: ".count)))
    require(key.isValidSignature(signature ?? Data(),for:xml))
    let document = try XMLDocument(data:xml,options:.nodeLoadExternalEntitiesNever)
    let item = try document.nodes(forXPath:"/rss/channel/item")
    require(item.count == 1)
    let url = try item[0].nodes(forXPath:"enclosure/@url").first?.stringValue
    let tag = try item[0].nodes(forXPath:"sparkle:version").first?.stringValue
    let encoded = try item[0].nodes(forXPath:"enclosure/@sparkle:edSignature").first?.stringValue
    require(url == args[4] && tag == args[5])
    let archive = try Data(contentsOf:URL(fileURLWithPath:args[3]),options:.mappedIfSafe)
    require(key.isValidSignature(Data(base64Encoded:encoded ?? "") ?? Data(),for:archive))
}
do { try verify() } catch { require(false) }
SWIFT
    echo '更新清单和安装包的 Ed25519 签名已验证。'
else
    [[ "$(digest "$work/SHA256SUMS")" == "$pinned_sums" ]] ||
        fail '当前脚本没有这个版本的预置指纹。请重新获取最新安装脚本或使用带 Swift 的 Mac 验证签名。'
    echo '已核对安装脚本内置的正式版指纹。'
fi

ditto -x -k "$work/$archive" "$work/extracted"
app="$work/extracted/OctoMark.app"
plist="$app/Contents/Info.plist"
[[ -d "$app" && ! -L "$app" && -f "$plist" && ! -L "$plist" ]] || fail '安装包结构异常。'
codesign --verify --deep --strict "$app" || fail '应用代码签名校验失败。'
check_field() {
    [[ "$(plutil -extract "$1" raw "$plist")" == "$2" ]] || fail "应用信息不匹配（$1）。"
}
check_field CFBundleIdentifier studio.octomark.mac
check_field CFBundleExecutable OctoMark
check_field CFBundleShortVersionString "$version"
check_field CFBundleVersion "$version"
check_field SUPublicEDKey "$public_key"
check_field SUFeedURL "$releases/latest/download/appcast.xml"
echo "OctoMark $version 已通过完整性和应用身份校验。"
[[ "$mode" != --verify-only ]] || exit 0

check_destination
# Only the staged, verified bundle is eligible. -s never follows symlinks.
xattr -drs com.apple.quarantine "$app" || fail '无法处理应用的下载隔离标记。'
mv -n "$app" "$apps/"
[[ ! -e "$app" && -d "$destination" ]] || fail '目标路径已被占用，已有应用未改动。'
echo "已安装到 $destination"
if [[ "$mode" == install ]]; then
    open "$destination" || fail '安装已完成，请从访达打开 OctoMark。'
fi
