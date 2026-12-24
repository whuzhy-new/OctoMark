#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
variant="${1:-user}"
build="${2:-.build/native/OctoMark}"
source Tools/sparkle.sh
prepare_sparkle
version="${3:-1.2.1}"
if [[ "$variant" == "qa" ]]; then
  name="OctoMark QA"; bundle="studio.octomark.mac.qa"; target="QA/$name.app"
else
  name="OctoMark"; bundle="studio.octomark.mac"; target="$variant/$name.app"
  if [[ -e "$target" ]]; then echo "保留现有应用，请使用新的输出目录。"; exit 1; fi
fi
mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"
ditto Resources "$target/Contents/Resources"
ditto "$sparkle_dir/Sparkle.framework" "$target/Contents/Frameworks/Sparkle.framework"
printf '\n\nSparkle %s\n\n' "$sparkle_version" >> "$target/Contents/Resources/Licenses.txt"
cat "$sparkle_dir/LICENSE" >> "$target/Contents/Resources/Licenses.txt"
cp "$build" "$target/Contents/MacOS/$name"
chmod 755 "$target/Contents/MacOS/$name"
cat > "$target/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundleDisplayName</key><string>$name</string>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>OctoMark.icns</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string></array>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHumanReadableCopyright</key><string>OctoMark</string>
</dict></plist>
PLIST
if [[ "$variant" != "qa" ]]; then
  plist="$target/Contents/Info.plist"
  plutil -insert SUFeedURL -string "$sparkle_releases/latest/download/appcast.xml" "$plist"
  plutil -insert SUPublicEDKey -string "$sparkle_public_key" "$plist"
  plutil -insert SUScheduledCheckInterval -integer 86400 "$plist"
  for setting in SUEnableAutomaticChecks SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do
    plutil -insert "$setting" -bool true "$plist"
  done
  for setting in SUAllowsAutomaticUpdates SUAutomaticallyUpdate SUSendProfileInfo; do
    plutil -insert "$setting" -bool false "$plist"
  done
  plutil -insert UTImportedTypeDeclarations -json '[{"UTTypeIdentifier":"net.daringfireball.markdown","UTTypeDescription":"Markdown 文稿","UTTypeConformsTo":["public.plain-text"],"UTTypeTagSpecification":{"public.filename-extension":["md","markdown"],"public.mime-type":["text/markdown"]}}]' "$target/Contents/Info.plist"
  plutil -insert CFBundleDocumentTypes -json '[{"CFBundleTypeName":"Markdown 文稿","CFBundleTypeRole":"Editor","LSHandlerRank":"Alternate","LSItemContentTypes":["net.daringfireball.markdown"],"CFBundleTypeExtensions":["md","markdown"]}]' "$target/Contents/Info.plist"
fi
plutil -lint "$target/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$target"
codesign --verify --deep --strict "$target"
echo "$target"
