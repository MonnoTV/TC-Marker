#!/bin/zsh
# Baut die App. Ohne Argument nach /Applications, sonst in den angegebenen Ordner.
set -e
hier="${0:A:h}"; version="$(<"$hier/VERSION")"; ziel="${1:-/Applications}/TC Marker.app"; tmp="$(mktemp -d)/TC Marker.app"
mkdir -p "$tmp/Contents/MacOS" "$tmp/Contents/Resources"
swiftc -O -swift-version 5 -enforce-exclusivity=unchecked -target arm64-apple-macosx14.0 -o "$tmp/Contents/MacOS/TC Marker" "$hier"/quellen/*.swift
cp -R "$hier/ui" "$tmp/Contents/Resources/ui"
[ -f "$hier/Symbol.icns" ] && cp "$hier/Symbol.icns" "$tmp/Contents/Resources/"
cat > "$tmp/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>TC Marker</string><key>CFBundleDisplayName</key><string>TC Marker</string>
<key>CFBundleIdentifier</key><string>io.github.monnotv.tcmarker</string><key>CFBundleExecutable</key><string>TC Marker</string>
<key>CFBundleIconFile</key><string>Symbol</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string><key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M)</string>
<key>NSMicrophoneUsageDescription</key><string>Damit TC Marker eingehenden LTC an einem Audio-Eingang lesen und anzeigen kann. Es wird nichts aufgenommen.</string>
<key>LSMinimumSystemVersion</key><string>14.0</string><key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Damit Companion TC Marker fernsteuern kann und NDI-Empfänger das Video finden.</string>
<key>NSBonjourServices</key><array><string>_ndi._tcp</string></array>
<key>CFBundleDevelopmentRegion</key><string>en</string><key>LSApplicationCategoryType</key><string>public.app-category.music</string>
<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>TC-Marker-Projekt</string><key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>Owner</string><key>LSItemContentTypes</key><array><string>io.github.monnotv.tcmarker.projekt</string></array></dict></array>
<key>UTExportedTypeDeclarations</key><array><dict><key>UTTypeIdentifier</key><string>io.github.monnotv.tcmarker.projekt</string><key>UTTypeDescription</key><string>TC-Marker-Projekt</string><key>UTTypeConformsTo</key><array><string>public.json</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>tcmarker</string><string>cuemarker</string></array></dict></dict></array>
</dict></plist>
P
# Texte, die macOS selbst zeigt (Mikrofonfreigabe, Dateityp), folgen der Sprache vom System oder der Wahl in der App
for s in de en; do mkdir -p "$tmp/Contents/Resources/$s.lproj"; done
cat > "$tmp/Contents/Resources/de.lproj/InfoPlist.strings" <<P
"NSMicrophoneUsageDescription" = "Damit TC Marker eingehenden LTC an einem Audio-Eingang lesen und anzeigen kann. Es wird nichts aufgenommen.";
"NSLocalNetworkUsageDescription" = "Damit Companion TC Marker fernsteuern kann und NDI-Empfänger das Video finden.";
"TC-Marker-Projekt" = "TC-Marker-Projekt";
P
cat > "$tmp/Contents/Resources/en.lproj/InfoPlist.strings" <<P
"NSMicrophoneUsageDescription" = "So that TC Marker can read and show incoming LTC on an audio input. Nothing is recorded.";
"NSLocalNetworkUsageDescription" = "So that Companion can remote control TC Marker and NDI receivers can find the video.";
"TC-Marker-Projekt" = "TC Marker Project";
P
codesign --force --sign - "$tmp" 2>/dev/null
rm -rf "$ziel"; mkdir -p "${ziel:h}"; cp -R "$tmp" "$ziel"; rm -rf "${tmp:h}"
echo "Fertig: $ziel"
