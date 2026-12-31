#!/bin/zsh
# Baut die Windows-Version auf dem Mac. Braucht .NET 10 in ~/.dotnet. Argument: Zielordner, sonst ~/Downloads. Optional zweites Argument: win-x64 oder win-arm64
set -e
hier="${0:A:h}"; version="$(<"$hier/../VERSION")"; ziel="${1:-$HOME/Downloads}"; art="${2:-win-x64}"; tmp="$(mktemp -d)"; export DOTNET_ROOT="$HOME/.dotnet" DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
rsync -a --exclude bin --exclude obj "$hier/" "$tmp/src/"
"$HOME/.dotnet/dotnet" publish "$tmp/src/App/TCMarker.csproj" -c Release -r "$art" "-p:Version=$version" "-p:InformationalVersion=$version-$(date +%Y%m%d%H%M)" -o "$tmp/TC Marker" 2>&1 | grep -E "error|warning CS" | sort -u || true
[ -f "$tmp/TC Marker/TC Marker.exe" ]
cp "$hier/App/bruecke.js" "$tmp/TC Marker/"; cp -R "$hier/../ui" "$tmp/TC Marker/ui"
mkdir -p "$ziel"; rm -f "$ziel/TC Marker Windows.zip"; (cd "$tmp" && zip -qry -X "$ziel/TC Marker Windows.zip" "TC Marker"); rm -rf "$tmp"; echo "Fertig: $ziel/TC Marker Windows.zip"
