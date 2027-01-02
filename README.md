# TC Marker

App für Mac und Windows: Song laden, Cues per Taste setzen und mit Timecode ins Lichtpult bringen. grandMA3 bekommt fertige Sequences und die Timecode-Show, grandMA2 nur die Timecode-Show.

- Multitracks, Tempo und Beatgrid
- Automatische Cues auf Kick, Snare, Hi-Hat, Toms und Becken
- LTC und MTC rein und raus, LTC rein direkt auf LTC raus durchreichen
- Live: dem Timecode am Eingang folgen, mit Countdown zu Cues und Markern
- Fernsteuerung vom Stream Deck über Bitfocus Companion
- Cues direkt am Pult drücken und aufnehmen (grandMA3, über OSC)
- Timecode-Shows vom Pult importieren, mit Vorschau
- Video ausrichten und per NDI ausgeben
- Deutsch und Englisch
- Updates direkt in der App

> The app is available in German and English (Settings, top right). This manual is German only.

## Download

| System | Download | Voraussetzung |
|---|---|---|
| **Mac** | [**TC-Marker-Mac.zip**](https://github.com/MonnoTV/TC-Marker/releases/latest/download/TC-Marker-Mac.zip) | Apple Silicon (M1 oder neuer), macOS 14 oder neuer |
| **Windows** | [**TC-Marker-Windows.zip**](https://github.com/MonnoTV/TC-Marker/releases/latest/download/TC-Marker-Windows.zip) | 64-Bit-Windows 10 oder 11 |

Stand: Version 2.3, in Entwicklung. Was noch nicht getestet ist, steht unter [Stand und Grenzen](#stand-und-grenzen).

**Inhalt:** [Installieren](#installieren) · [Updates](#updates) · [Schnellstart](#schnellstart) · [Handbuch](#handbuch) · [Tasten](#tasten) · [Wenn etwas nicht geht](#wenn-etwas-nicht-geht) · [Selbst bauen](#selbst-bauen) · [Lizenz](#lizenz)

---

## Installieren

### Mac

1. `TC-Marker-Mac.zip` laden und doppelklicken, falls es nicht schon entpackt ist.
2. `TC Marker.app` in den Ordner **Programme** ziehen.
3. App öffnen. macOS blockiert sie beim ersten Mal, weil sie nicht von Apple beglaubigt ist. So erlaubst du sie:
   - **macOS 15 oder neuer:** Meldung mit «Fertig» schließen. Dann **Systemeinstellungen → Datenschutz & Sicherheit**, ganz nach unten, bei TC Marker **«Dennoch öffnen»**.
   - **macOS 14:** Rechtsklick auf die App → **Öffnen** → **Öffnen**.
4. Fragt macOS nach dem Mikrofon: Das braucht nur LTC rein. Aufgenommen wird nichts.

Geht es so nicht auf (oder heißt es «beschädigt»), im Terminal:

```sh
xattr -dr com.apple.quarantine "/Applications/TC Marker.app"
```


### Windows

1. `TC-Marker-Windows.zip` laden.
2. Rechtsklick auf das ZIP → **Alle extrahieren**, zum Beispiel nach `Dokumente`. Nicht direkt aus dem ZIP starten.
3. Im Ordner `TC Marker` die Datei `TC Marker.exe` starten. Die anderen Dateien müssen daneben liegen bleiben.
4. Warnt Windows («Der Computer wurde durch Windows geschützt»): **Weitere Informationen → Trotzdem ausführen**. Die App ist nicht signiert.

Installiert werden muss nichts, .NET ist dabei. Die **Microsoft Edge WebView2 Runtime** ist auf Windows 11 normal schon da, sonst gibt es sie kostenlos bei Microsoft.


### Zusatzprogramme, nur wenn du sie brauchst

| Wofür | Mac | Windows |
|---|---|---|
| MTC an die onPC auf demselben Rechner | nichts | [loopMIDI](https://www.tobias-erichsen.de/software/loopmidi.html) |
| Video per NDI | Capture oder die [NDI Tools](https://ndi.video) | [NDI Tools](https://ndi.video) |

---

## Updates

Ab Version 2.1 sucht die App bei jedem Start nach einer neuen Version. Gibt es eine, reicht **«Jetzt aktualisieren»**: Sie lädt, ersetzt sich selbst und startet neu. Projekte und Einstellungen bleiben.

- Installiert wird nie von allein, und während ein Song oder LTC läuft, geht kein Fenster auf. Oben steht dann nur der Knopf «Update».
- Von Hand suchen: Einstellungen → Info → «Jetzt suchen».
- **«Version überspringen»** im Hinweis: Diese Version meldet sich nicht mehr, unter Info gibt es sie trotzdem.
- Wer beim Start gar nicht suchen lassen will, nimmt unter Einstellungen → Info den Haken weg.
- Geladen wird nur, was mit dem Schlüssel des Herausgebers unterschrieben ist.
- Mac: Die App muss im Ordner **Programme** liegen. Nach einem Update fragt macOS wieder nach dem Mikrofon.
- Windows: Liegt die App in einem geschützten Ordner, fragt Windows beim Update **«Änderungen zulassen?»**. Das geht ab Version 2.3.2. Wer mit einer älteren Version in so einem Ordner sitzt, entpackt 2.3.2 einmal von Hand.
- Von 2.0 auf 2.1 einmal von Hand: neue Version laden und die alte ersetzen.

Zum Prüfen fragt die App nur bei GitHub nach der neuesten Version. Anmelden muss man sich nicht.

---

## Schnellstart

1. **Song laden:** Ordner mit den Stems ins Fenster ziehen.
2. **Auf Cue Mode schalten:** Knopf «Marker Mode» oben neben den BPM. Die App startet immer im Marker Mode.
3. **Tempo prüfen:** Passt das Raster nicht zum Song, oben auf die BPM klicken.
4. **Cues setzen:** Leertaste startet den Song, `1` bis `0` setzt Cues in die Spuren.
5. **Exportieren:** Cmd+E (Windows: Strg+E), grandMA3 oder grandMA2 wählen.
6. **Am Pult:** das Plugin importieren und antippen (MA3) oder die Timecode-Datei importieren (MA2).

---

## Handbuch

### Songs und Projekte

- Ein Ordner mit Stems wird ein Song. Ein Ordner mit mehreren Songs lädt alle. Einzelne Dateien werden je ein Song.
- Audio: WAV, AIFF, MP3, M4A, AAC, FLAC, OGG, auf dem Mac auch CAF, unter Windows auch WMA.
- Click, Guide und fertige Mixe sind automatisch stumm. Mute, Solo und Lautstärke im Reiter «Stems». Ist ein Stem auf Solo, nimmt «Clear Solo» oben rechts alle Solos zurück.
- Projekte sichern mit Cmd+S (`.tcmarker`). Beim nächsten Start ist der letzte Stand wieder da.
- Die Audiodateien werden nur verlinkt, nicht kopiert. Stick oder Netzlaufwerk nicht abziehen, solange der Song offen ist.
- **Fehlende Dateien:** Fehlt beim Öffnen etwas, fragt die App nach einem Ordner und sucht alles darin zusammen. «Als zusätzlichen Ort speichern» behält den alten Pfad, so findet jeder Rechner seine Dateien selbst. Von Hand: Menü «Fehlende Dateien suchen …».
- Song-Einstellungen (Timecode-Start, Framerate, Vorlauf): Doppelklick auf den Song-Reiter.

### Tempo und Beatgrid

Ein Klick auf die BPM oben öffnet: BPM von Hand, Taktart, Einrasten (Viertel bis Sechzehntel), «Tempo tippen», «Zählzeit 1 ist hier» und «Neu erkennen». Zuerst das Raster richtig stellen, dann Cues setzen, sonst rasten sie falsch ein.

### Marker Mode und Cue Mode

Der Knopf oben neben den BPM schaltet um.

- **Marker Mode:** `1` bis `0` springt zu Marker 1 bis 10, mit Shift zu 11 bis 20. Eine freie Taste setzt sofort einen neuen Marker an der aktuellen Stelle. Die Nummern gehen nach der Reihenfolge im Song. Läuft der Song, wartet der Sprung aufs Taktende (gelbe Linie), Esc bricht ab. Unter Einstellungen → Marker Mode geht auch «Am nächsten Marker» oder «Sofort». Liegt das Ziel außerhalb vom Loop, wird die Auswahl aufgehoben.
- **Cue Mode:** `1` bis `0` setzt einen Cue in die Spur.

### Cues bearbeiten

- In der Cueliste Name, Zeit und Fade direkt ändern. Fade als `2` oder `1/3` (rein/raus).
- Cues lassen sich in der Zeitleiste ziehen.
- Mehrere wählen mit Cmd-Klick (Windows: Strg-Klick), einen Bereich mit Shift-Klick.
- **In eine andere Spur:** in der Cueliste am Spurnamen oder Farbfeld anfassen und auf die Spur ziehen, mit Option (Windows: Alt) kopieren. Oder Rechtsklick auf die Zeile. Liegt dort schon ein Cue zur gleichen Zeit, bleibt der gezogene, wo er ist.
- Widerrufen mit Cmd+Z (Strg+Z).

### Automatische Cues

1. Bereich in der Wellenform ziehen (oder mit `I` und `O` setzen).
2. Oben rechts «Automatische Cues».
3. Kick, Snare, Hi-Hat, Toms, Becken, Alle, jeden Beat oder jeden Takt wählen.
4. «Cues setzen».

**Achtung:** «Vorhandene im Bereich ersetzen» ist ab Werk an. Cues, die in der Zielspur schon im Bereich liegen, werden dann ersetzt. Haken raus, wenn sie bleiben sollen.

Empfindlichkeit, jeder n-te Schlag und Einrasten sind einstellbar. Die Einstellungen bleiben für den nächsten Bereich stehen, nur ein getippter Name nicht. Die Erkennung ist nicht fehlerfrei, vor allem bei Becken: kurz nachkontrollieren.

### Was im Pult daraus wird

Gilt für die ganze Spur, einstellbar beim automatischen Setzen oder im Spurfenster (⋯ oder Rechtsklick):

- **Jeder Schlag neu:** 28 Kicks werden 28 Cues.
- **Immer derselbe:** eine Sequence mit einem Cue, der Timecode springt bei jedem Schlag wieder darauf.
- **Wechsel:** läuft im Kreis über 2, 3, 4 oder 8 Cues. Name und Fade gelten für alle Schläge mit derselben Cue-Nummer.
- **Wechsel 1, 3 (mit Follow):** für Sequences, bei denen Cue 2 und 4 Follow-Cues sind.
- **Nummern frei:** Cues dürfen mehrfach und durcheinander kommen, wie eine Sequence mit Gotos. Import und Aufnahme stellen das selbst ein.

Zurück auf «Jeder Schlag neu» holt die alten Namen und Fades wieder.

**Tipp für einen Bump:** Cue mit Licht auf, dahinter ein Follow-Cue mit Licht zu. Beim Wechsel die Follow-Cues als 1.5 und 2.5 einfügen, die Schläge springen weiter auf 1 und 2.

### Spuren und Tags

- **Ab Werk:** Song, Kick 1, Kick 2, Snare 1, Snare 2, Hit 1, Hit 2. Automatisch erkannte Kicks landen in Kick 1, Snares in Snare 1, der Rest in Hit 1, jeder Takt in Song.
- **Viele Spuren:** Bis zu 64 je Projekt. Sie bleiben gut lesbar hoch, der Rest lässt sich scrollen oder rechts am Balken ziehen.
- **Standardspuren** (Einstellungen): Name, Farbe, Reihenfolge, Cue-Modus, fester Executor für MA3 und MA2 und das Ziel der erkannten Schläge. Gilt für neue Projekte. «Auf Projekt anwenden» passt das offene an: Spuren mit Cues bleiben, leere fallen weg.
- **Spur löschen** (⋯ an der Spur): gilt nur für den offenen Song, auch ihre Cues werden nur dort gelöscht. «+ Spur» holt sie zurück. Eine selbst angelegte Spur verschwindet ganz, wenn sie in jedem Song gelöscht ist.
- **Tags:** im Spurfenster, mehrere je Spur. Fest sind Licht, Video und SFX, eigene über «+ Eigener». «Nach Tags» über der Cueliste gruppiert, Klick auf die Gruppe klappt sie zu. Der Export ignoriert Tags.

### Marker

- `M` setzt einen Marker an der aktuellen Stelle. Steht der Song, fragt die App gleich nach dem Namen. Im Marker Mode geht auch eine freie Zahlentaste, dann ohne Nachfrage.
- Im Lineal: ziehen verschiebt, Klick springt hin, Doppelklick benennt oder löscht.
- Beim Laden kommen Marker automatisch aus den Cue-Punkten der WAVs oder aus dem Reaper-Projekt im Song-Ordner. Nochmal holen: Song-Einstellungen → «Marker neu einlesen».
- Im Reiter «Marker» stehen alle mit Zeit, Text und Takt und lassen sich direkt ändern.

### Tracks: Songs schneiden und aneinanderhängen

Im Reiter «Tracks» ist jeder Track ein Clip auf der Zeitachse.

- **Verschieben:** ziehen. Rastet an Trackkanten, Markern, Playhead und Songanfang, mit Alt frei.
- **Schneiden:** an den Kanten ziehen. «Schnitt aufheben» holt alles zurück. Die Dateien bleiben unverändert.
- **Anhängen:** «+ Track» nimmt Dateien, einen Ordner oder einen Song aus dem Projekt mit seinen Cues und Markern, aber ohne sein Video. «Hinten dran» legt den gewählten Track ans Ende.
- **Abgleichen:** «Am Ton ausrichten» sucht den Versatz am Ton, bei Zweifel «Nächste Stelle». Von Hand im Feld «Beginn»: Pfeil hoch/runter schiebt um 1 ms, mit Shift um 10 ms.
- Jeder angehängte Track hat sein eigenes Tempo und Beatgrid. Cues und Marker wandern mit ihrem Track, außer du nimmst den Haken dafür raus.
- Einzelne Stems lassen sich über ⋯ in einen eigenen Track lösen.

### Export für grandMA3

Cmd+E (Strg+E), dann «In die onPC auf diesem Mac/Rechner» oder «In Ordner oder USB …». Am Pult das Plugin importieren und antippen. Die App zeigt die Schritte nach dem Export an.

**Im Exportfenster:**

- **Songs:** nur dieser oder alle.
- **Sequences:** eine pro Spur oder eine pro Song.
- **Sequences ab / Timecode ab / Page:** die ersten freien Nummern, ab denen angelegt wird.

**Nochmal exportieren:**

- Sind Nummern belegt, fragt das Plugin: **Aktualisieren** oder **Neu anlegen**.
- Cues und Marker liegen auf der echten Timecode-Zeit (Start 11h = Cues ab 11h, Offset 0), der Slot ist «Selected». Eigene Track Groups mit altem Offset behalten ihn beim Aktualisieren, die Zeiten stimmen trotzdem.
- **Aktualisieren** behält die Werte in den Cues, **setzt aber Namen und Fades neu** so wie in TC Marker. Am Pult geänderte Namen und Fades sind dann weg. Gelöscht wird in Sequences nichts.
- Ausnahme: Eine im Reiter «Pult» fest eingetragene Sequence, die es schon gibt, behält auch Namen und Fades. Dazu kommen nur fehlende Cues.
- Ein belegter Executor wird nicht überschrieben, das Plugin meldet ihn.

**Haken «Sequences und Executoren» an:** beides wird angelegt.

- Jeder Song bekommt seine Page, die Song-Sequence liegt auf Fader 6 (206).
- Die anderen Spuren gehen zuerst auf X1 bis X8 (291 bis 298), dann X9 bis X16 (191 bis 198), danach ab 201 aufwärts.
- Feste Zuweisungen aus dem Reiter «Pult» gehen vor. Was schon auf der Page liegt, zieht nicht um.

**Haken aus:** nur Timecode-Events und Marker. Die Sequences müssen schon im Pult sein (feste Nummer aus dem Reiter «Pult», sonst ab der Nummer im Exportfenster). Fehlt ein Cue, lässt das Plugin das Event aus und meldet es. Fehlt die ganze Sequence, bekommt die Spur Go+-Events ohne Ziel.

**Reiter «Pult»:** je Song und Spur eine feste Sequence und ein Executor (`1.201` = Page 1, Executor 201, ohne Punkt gilt Page 1). «Leere Felder füllen …» vergibt den Rest für alle Songs fortlaufend.

### Export für grandMA2

Kein Plugin, je Song eine Timecode-Datei für `gma2/importexport`. Marker werden nicht mitexportiert. Sequences und Executoren legst du selbst an, der Export zeigt dir die Liste und den Import-Befehl, zum Beispiel:

```
Import "TCMarker_1_Songname" At Timecode 1
```

**Noch nicht am Pult getestet:** erst in einer leeren Testshow ausprobieren.

### Import vom Pult

Cmd+I (Strg+I): eine aus grandMA3 oder grandMA2 exportierte Timecode-Show (XML) holen.

- Im Fenster den Song wählen, Tracks an- und abwählen und je Track die Spur bestimmen.
- Passt kein Song zur Zeit, legt die App einen neuen mit Name und Start aus der Datei an. Audio kommt danach im Reiter «Stems» dazu.
- Leere Spuren räumt sie auf Wunsch weg. Fader-Fahrten und Off kommen nicht mit.

### Cues vom Pult aufnehmen (grandMA3)

Du drückst am Pult Go, TC Marker schreibt den Cue mit Nummer und Name an die aktuelle Stelle. Jede Sequence bekommt ihre eigene Spur.

1. **TC Marker:** Einstellungen → Netzwerk → Fernsteuerung einschalten («Nur dieser Rechner» für die onPC auf demselben Rechner, sonst «Im Netzwerk»), dann die Aufnahme unter «Cues vom Pult aufnehmen».
2. **MA3:** Menu → In & Out → OSC, neue Zeile mit IP und Port aus TC Marker (ab Werk 9010), Mode UDP, Prefix leer, Send auf Yes. Oben «Enable Output» an und bei «Interface» das Netzwerk zu TC Marker wählen, für die onPC auf demselben Mac `lo0`.
3. Oben in TC Marker **«Vom Pult»** einschalten, Song oder Live laufen lassen und am Pult die Cues drücken.

- **Es kommt nichts an:** Ist das Netzwerk-Symbol unten rechts in der MA3 rot, sendet sie kein OSC. Dort bei «MA-Net Interface» eins mit Verbindung wählen.
- **Follow- und Time-Cues** schickt das Pult wie ein normales Go+. Nach der Aufnahme fragt TC Marker, ob sie raus sollen.
- **Flash und Temp** kommen ohne Cue-Nummer. Dann gilt der laufende Cue, sonst der erste.

**Umgekehrt** steuert das Pult TC Marker: in der OSC-Zeile zusätzlich «Send Command» auf Yes, dann im Macro zum Beispiel `SendOSC 1 "/tcmarker/live,i,1"`.

### Timecode

- **Ausgeben:** zuerst unter Einstellungen → Ein- und Ausgänge den Ausgang wählen, dann oben **LTC** oder **MTC** einschalten. Der Timecode läuft mit Play. LTC ist nach jedem Start wieder aus.
- **Startzeit:** auf die große Uhr oben klicken. Bei «Song startet» die Startzeit eintippen oder bei «Hier ist» den Timecode für die aktuelle Position. Alle Songs auf einmal im Reiter «Timecode».
- **Reiter «Timecode»:** Uhren für MTC raus, LTC raus, MTC rein und LTC rein. Läuft ein Timecode, ist seine Uhr grün.
- **Ein- und Ausgänge** wählst du in den Einstellungen. Den Kanal bei LTC rein findet die App selbst. Hat dein Gerät nur zwei Kanäle, läuft mit LTC die Musik mono auf dem einen und der Timecode auf dem anderen.
- **Link LTC rein auf LTC raus:** Der eingehende Timecode geht neu erzeugt wieder raus, auch ohne laufenden Song. Solange der Link an ist, kommt kein LTC aus dem Song. Nach jedem Start ist er aus.
- **After Roll** (Standard 0,5 s): Reißt das Signal ab, läuft die Uhr so lange gelb weiter und bleibt dann stehen. 0 schaltet es aus.

**MTC an die onPC, Mac:** TC Marker **vor** der onPC starten. In der onPC den Eingang «TC Marker MTC» wählen.

**MTC an die onPC, Windows:** in loopMIDI einen Port anlegen, in TC Marker unter Ein- und Ausgänge anhaken, in der onPC als MIDI-Eingang wählen.

### Video und NDI

- Video laden oder reinziehen (MP4, MOV, M4V, unter Windows auch MKV, WEBM, AVI, WMV). Die App sucht die passende Stelle am Ton, auch wenn das Video kürzer, länger oder mitten aus einem Mitschnitt ist. Ist sie unsicher, bietet sie «Nächste Stelle» an.
- **Vorschau:** Trennlinie zwischen Liste und Video ziehen, Doppelklick macht groß und wieder klein. Volle Auflösung im eigenen Fenster: Cmd+Option+V (Strg+Alt+V).
- **NDI:** Knopf oben, die Quelle heißt «TC Marker». Bildgröße, Bildrate und «Bild früher (ms)» unter Einstellungen → Ein- und Ausgänge. Richtwert: 4K mit 30 fps rund 200 Mbit/s, 1080p mit 30 fps rund 100.

### Live

«Live» oben einschalten: TC Marker folgt dem LTC oder MTC am Eingang, öffnet den passenden Song und zeigt unten eine große Uhr und die nächsten Cues und Marker mit Countdown, z. B. zum Einzählen über Intercom.

- Welche Spuren zählen, wählst du über der Liste. «− 7 Zeilen +» stellt die Größe ein.
- Der Ton ist ab Werk stumm. Eigenes LTC und MTC sendet die App in Live nicht.
- Das Projekt reicht, die Audiodateien müssen nicht auf dem Rechner liegen.

### Companion und Fernsteuerung

TC Marker lässt sich mit [Bitfocus Companion](https://bitfocus.io/companion) vom Stream Deck bedienen: Timecode auf den Tasten, Play und Pause, Loop, Marker setzen und anspringen, Cues, Songs, Stems, LTC, MTC und Live.

1. Einstellungen → Netzwerk → Fernsteuerung einschalten (ab Werk aus).
2. «Companion-Modul speichern …» und in Companion unter «Modules» mit «Import module package» laden.
3. Verbindung «TC Marker» anlegen, IP und Port aus TC Marker eintragen.

**Fertige Seiten für 15 Tasten** (ab 2.3.4, Companion 5.1 oder neuer): «Fertige Seiten speichern …» legt Probe, Programmieren und Show in deine Downloads. Nach dem Modul und der Verbindung jede Datei in Companion unter «Import / Export» importieren und auf drei Seiten hintereinander legen. Die Taste unten rechts blättert. Auf «Show» lösen LTC, MTC, Live, Song vor und zurück und Pause erst nach 1 Sekunde Halten aus.

OSC hat kein Passwort. Im Show-Netz das passende Netzwerk wählen und nur die IP vom Companion-Rechner zulassen.

Im selben Reiter: Netzwerk, Quellenname und Gruppen für NDI.

### Einstellungen und Sprache

Cmd+Komma (Strg+Komma) oder der Knopf oben. Seiten: Standardspuren, Marker Mode, Ein- und Ausgänge, Netzwerk, Info. Die Sprache wechselst du oben rechts mit **Deutsch | English**. Beim ersten Start gilt die Sprache vom System. Deine eigenen Namen für Spuren, Cues, Marker und Tags werden nicht übersetzt.

Passt oben nicht alles ins Fenster, liegt der Rest im Menü ⋯. Unten zeigt eine Leiste CPU, GPU und RAM vom ganzen Rechner.

---

## Tasten

Unter Windows Strg statt Cmd.

| Taste | Was passiert |
|---|---|
| Leertaste | Start / Stopp |
| `1` … `0` | Cue Mode: Cue setzen. Marker Mode: zu Marker 1–10 (mit Shift 11–20), freie Taste setzt einen |
| ← → | einen Beat zurück / vor (mit Shift ein Frame) |
| ↑ ↓ | voriger / nächster Cue (mit Shift Marker) |
| `M` | Marker setzen |
| `S` | gewählten Cue auf den Playhead setzen |
| `L` / `F` | Name / Fade vom Cue ändern |
| `I` / `O` | Anfang / Ende vom Bereich |
| `N` | Einrasten an/aus |
| `R` | Loop an/aus |
| `+` `-` | Zoom |
| `<` `>` | voriger / nächster Song |
| `,` oder Pos1 | zum Anfang |
| ⌫ / Entf | löschen |
| Esc | Auswahl oder wartenden Sprung abbrechen |
| Cmd+L | Songs laden |
| Cmd+N / O / S | neues Projekt / öffnen / sichern (Cmd+Shift+S: sichern unter) |
| Cmd+Z / Cmd+Shift+Z | widerrufen / wiederholen |
| Cmd+E / Cmd+I | Export fürs Pult / Import vom Pult |

---

## Wenn etwas nicht geht

| Problem | Lösung |
|---|---|
| Mac: App lässt sich nicht öffnen | [Installieren](#mac), Schritt 3 |
| Zahlentasten setzen keine Cues | Oben auf «Cue Mode» schalten |
| Es kommt kein Timecode an | Oben LTC oder MTC einschalten, Ausgang in den Einstellungen wählen, Song starten |
| Cues rasten daneben ein | BPM oben anklicken, Tempo und «Zählzeit 1» richtigstellen |
| onPC findet «TC Marker MTC» nicht (Mac) | TC Marker zuerst starten, dann die onPC |
| NDI-Knopf meldet, dass etwas fehlt | NDI Tools von [ndi.video](https://ndi.video) installieren |
| Update: «Zieh TC Marker zuerst in Programme» | App beenden, in Programme ziehen, von dort starten |
| LTC rein zeigt nichts | Eingang in den Einstellungen wählen, Mikrofonfreigabe erlauben |

Fehler meldest du am schnellsten über **Einstellungen → Info → «Fehler melden»**, Version und System stehen dann schon drin (GitHub-Konto nötig). Kontakt: GitHub [MonnoTV](https://github.com/MonnoTV) ([Fehler melden](https://github.com/MonnoTV/TC-Marker/issues)) oder Discord `monnotv`.

---

## Stand und Grenzen

- Die **Windows-Version** ist unter Windows erst wenig getestet.
- **LTC** (rein, raus, Link) ist noch an keinem Interface getestet.
- **Live** ist mit simuliertem MTC geprüft, noch nicht mit LTC und an keinem Pult.
- Das **Companion-Modul** ist noch an keinem Stream Deck getestet, die Live-Tasten noch nicht in Companion selbst.
- Der **MA2-Export** ist noch an keinem Pult getestet.
- **Aufnahme vom Pult** und **MA3-Export** sind mit der grandMA3 onPC 2.5.1 geprüft, die Aufnahme noch an keinem echten Pult. Das Plugin auf Englisch lief noch nicht in der onPC.

---

## Selbst bauen

**Mac** (Apple Silicon, macOS 14 oder neuer, Xcode Command Line Tools):

```sh
zsh bauen.sh            # nach /Applications (ersetzt eine vorhandene TC Marker.app)
zsh bauen.sh ~/Desktop  # in einen anderen Ordner
```

**Windows** (wird auf dem Mac gebaut, .NET 10 in `~/.dotnet`):

```sh
zsh windows/bauen.sh             # ZIP nach ~/Downloads
zsh windows/bauen.sh ~/Desktop win-arm64 # anderer Zielordner (absolut) und Architektur
```

## Lizenz

TC Marker ist Open Source unter der [GNU General Public License 3.0](LICENSE). Benutzen, ändern, weitergeben und verkaufen ist erlaubt. Wer eine geänderte Version weitergibt, muss den Quellcode unter derselben Lizenz offenlegen. Ohne Gewährleistung.

Copyright © 2026 MonnoTV

Fremde Teile unter MIT-Lizenz: NAudio (Windows-App) und `@companion-module/base` von Bitfocus (Companion-Modul).

grandMA2 und grandMA3 sind Marken der MA Lighting Technology GmbH, TC Marker gehört nicht dazu. NDI® ist eine eingetragene Marke der Vizrt NDI AB.
