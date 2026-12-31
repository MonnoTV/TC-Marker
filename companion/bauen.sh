#!/bin/zsh
# Packt das Companion-Modul und legt es als ../ui/companion-tcmarker.tgz in die App. Braucht Node 22 oder neuer und Internet für npm.
set -e
hier="${0:A:h}"; tmp="$(mktemp -d)"
cp -R "$hier/package.json" "$hier/main.js" "$hier/LICENSE" "$hier/companion" "$tmp/"
# Das Modul ist GPL-3.0 (steht so in manifest.json, das gilt fürs fertige Paket). Companions Bau-Werkzeug
# verlangt für den Quellcode trotzdem «MIT» in package.json, nur in dieser Kopie zum Bauen.
# Ins offizielle Modulverzeichnis von Companion kommt das Modul so nicht.
sed -i '' 's/"license": "GPL-3.0-only"/"license": "MIT"/' "$tmp/package.json"
(cd "$tmp" && npm install --silent && npx companion-module-build)
# Neu packen: im Paket darf kein Benutzername vom Rechner stehen
mkdir "$tmp/aus"; tar -xzf "$tmp"/*.tgz -C "$tmp/aus"
COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname "" --gname "" -czf "$hier/../ui/companion-tcmarker.tgz" -C "$tmp/aus" "$(ls "$tmp/aus")"
rm -rf "$tmp"; echo "Fertig: ui/companion-tcmarker.tgz"
