#!/bin/bash
# Create the three assets to publish together on a stable GitHub Release.
set -euo pipefail
cd "$(dirname "$0")/.."
source Tools/sparkle.sh
prepare_sparkle
version="${1:?usage: bash Tools/release.sh 1.2.0}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$(uname -m)" == arm64 ]] || exit 2
app="dist/$version/OctoMark.app"
if [[ ! -d "$app" ]]; then bash Tools/build.sh "dist/$version" "$version"; fi
plist="$app/Contents/Info.plist"
codesign --verify --strict --deep "$app"
for key in CFBundleVersion CFBundleShortVersionString; do
    [[ "$(plutil -extract "$key" raw "$plist")" == "$version" ]]
done
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "$sparkle_account" ]]
[[ "$(plutil -extract SUFeedURL raw "$plist")" == "$sparkle_releases/latest/download/appcast.xml" ]]
[[ "$(plutil -extract SUPublicEDKey raw "$plist")" == "$sparkle_public_key" ]]
[[ "$("$sparkle_dir/bin/generate_keys" --account "$sparkle_account" -p)" == "$sparkle_public_key" ]] || {
    echo "钥匙串中没有与 OctoMark 更新公钥对应的签名密钥。" >&2
    exit 1
}
installer="$PWD/install.sh"
output="dist/$version/release"
mkdir "$output"
archive="OctoMark-$version-macos-arm64.zip"
ditto -c -k --keepParent --sequesterRsrc "$app" "$output/$archive"
cd "$output"
signer=("$sparkle_dir/bin/sign_update" --account "$sparkle_account")
signature="$("${signer[@]}" -p "$archive")"
"${signer[@]}" --verify "$archive" "$signature"
length="$(stat -f '%z' "$archive")"
cat > appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>OctoMark</title>
    <sparkle:bundleIdentifier>$sparkle_account</sparkle:bundleIdentifier>
    <item>
      <title>OctoMark $version</title>
      <link>$sparkle_releases/tag/v$version</link>
      <description><![CDATA[<p>适用于搭载 Apple 芯片并运行 macOS 26 或更高版本的 Mac。</p><p>确认后将下载更新并验证签名。保存草稿后，OctoMark 会自动安装并重新启动。</p><p><a href="$sparkle_releases/tag/v$version">查看此版本的更新说明</a></p>]]></description>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <enclosure url="$sparkle_releases/download/v$version/$archive" length="$length" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
"${signer[@]}" appcast.xml
"${signer[@]}" --verify appcast.xml
shasum -a 256 "$archive" appcast.xml > SHA256SUMS
shasum -a 256 -c SHA256SUMS

# Pin the verified pair of hashes for first installs on Macs without Xcode.
fingerprint="$(shasum -a 256 < SHA256SUMS | awk '{print $1}')"
sed -i '' -E "s/^readonly pinned_sums=[a-f0-9]{64}$/readonly pinned_sums=$fingerprint/" "$installer"
grep -qx "readonly pinned_sums=$fingerprint" "$installer"
echo '已更新 install.sh 的首次安装指纹，请将其与本次发行一并提交。'
