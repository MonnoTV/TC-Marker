import Cocoa
import WebKit
import UniformTypeIdentifiers
import CoreAudio
import AVFoundation

let tonEndungen: Set<String> = ["wav", "aif", "aiff", "aifc", "mp3", "m4a", "aac", "flac", "caf", "ogg"], videoEndungen: Set<String> = ["mp4", "mov", "m4v"]

/// Nimmt Dateien und Ordner an, die auf das Fenster gezogen werden.
final class Ansicht: WKWebView {
    var abgelegt: ([URL]) -> Void = { _ in }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func prepareForDragOperation(_ s: NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        let u = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []; if !u.isEmpty { abgelegt(u) }; return !u.isEmpty }
}

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    var fenster: NSWindow!, web: Ansicht!, videoFenster: NSWindow?, videoStand: [String: Any] = [:]
    let ausgabe = Ausgabe(), mtc = MTC(), arbeit = DispatchQueue(label: "arbeit", qos: .userInitiated), langsam = DispatchQueue(label: "video", qos: .userInitiated)
    let updater = Updater()
    let fern = Fern(); var fernLaeuft = false, fernWach: NSObjectProtocol?, liveWach: NSObjectProtocol?
    let last = Auslastung(), ltcEin = LTCEin(); lazy var mtcEin = MTCEin { [unowned self] in [self.mtc.quelle] }
    var ladung = 0, offeneDatei: String?, wach: NSObjectProtocol?
    var seiten = 0, bildDa = false, bereit = false
    var startMerker: URL { Ordner.basis.appendingPathComponent(testlauf ? "start-test.flag" : "start.flag") }
    let ui = Bundle.main.resourceURL!.appendingPathComponent("ui")
    var autosave: URL { Ordner.basis.appendingPathComponent(testlauf ? "test.json" : "aktuell.json") }
    let testlauf = CommandLine.arguments.contains("--test")

    /// Beim ersten Start gilt die Sprache vom System, danach die Wahl in den Einstellungen. Testläufe sind Deutsch, außer mit --sprache en.
    func spracheLesen() {
        let a = CommandLine.arguments
        if testlauf { if let i = a.firstIndex(of: "--sprache"), a.count > i + 1 { sprache = a[i + 1] == "en" ? "en" : "de" }; return }
        if let s = UserDefaults.standard.string(forKey: "sprache") { sprache = s == "en" ? "en" : "de"; return }
        let s = Locale.preferredLanguages.first ?? "de"; sprache = s.hasPrefix("de") || s.hasPrefix("gsw") ? "de" : "en"
    }
    func spracheSkript() -> WKUserScript { WKUserScript(source: "window.SPRACHE='\(sprache)'", injectionTime: .atDocumentStart, forMainFrameOnly: true) }
    func oberflaecheLaden() { web.loadFileURL(ui.appendingPathComponent("index.html"), allowingReadAccessTo: URL(fileURLWithPath: "/")) }

    func applicationDidFinishLaunching(_ n: Notification) {
        spracheLesen()
        menue()
        _ = mtcEin; mtc.uhr = { [weak self] in guard let z = self?.ausgabe.zeit(), z.spielt else { return nil }; return (z.zeit, z.host) }
        ausgabe.ltcQuelle = { [ltcEin] in ltcEin.quelle() }
        ausgabe.meldung = { t in DispatchQueue.main.async { self.ereignis("meldung", ["text": t]) } }
        updater.melde = { [weak self] n, d in DispatchQueue.main.async { self?.ereignis(n, d) } }
        web = Ansicht(frame: .zero, configuration: konfig()); web.navigationDelegate = self; web.abgelegt = { [weak self] u in self?.nimm(u) }
        web.registerForDraggedTypes([.fileURL]); web.underPageBackgroundColor = NSColor(red: 0.06, green: 0.067, blue: 0.078, alpha: 1)
        fenster = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        fenster.title = "TC Marker"; fenster.appearance = NSAppearance(named: .darkAqua); fenster.titlebarAppearsTransparent = true; fenster.backgroundColor = web.underPageBackgroundColor
        fenster.minSize = NSSize(width: 720, height: 480); fenster.contentView = web; fenster.delegate = self; fenster.center(); if !testlauf { fenster.setFrameAutosaveName("Haupt") }
        // Ist der letzte Start nicht bis zur Oberfläche gekommen, wird erst nach einem Update gesucht
        if !testlauf || CommandLine.arguments.contains("--rettung") {
            let haengt = FileManager.default.fileExists(atPath: startMerker.path); FileManager.default.createFile(atPath: startMerker.path, contents: nil)
            if haengt { Task { @MainActor in await self.rette(); self.oberflaecheLaden() } } else { oberflaecheLaden() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 40) { if !self.bereit { Task { @MainActor in await self.rette() } } }
        } else { oberflaecheLaden() }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.videoTakt() }; RunLoop.main.add(t, forMode: .common)
        // Fernsteuerung: Befehle gehen an die Oberfläche, ihr Stand zurück ans Netz. Der Takt kommt von hier, damit er auch hinter anderen Fenstern läuft
        fern.befehl = { [weak self] a, v in let ms = Date().timeIntervalSince1970 * 1000; DispatchQueue.main.async { guard let self, self.bereit else { return }; self.ereignis("fern", ["a": a, "v": v, "ms": ms]) } }
        let f = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.fernTakt() }; RunLoop.main.add(f, forMode: .common)
        // Geräte im Blick behalten, auch wenn der Reiter Timecode zu ist
        let g = Timer(timeInterval: 2, repeats: true) { [weak self] _ in guard let self else { return }; self.ausgabe.pruefe(); self.fern.pruefe(); self.ndi.pruefe(); if self.ausgabe.ltcLink { _ = self.ltcEin.stand() } }; RunLoop.main.add(g, forMode: .common)
        if testlauf { fenster.orderBack(nil) } else { fenster.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    }
    func fernTakt() {
        guard fern.an, bereit, !fernLaeuft else { return }; fernLaeuft = true
        web.evaluateJavaScript("window.fernStand?fernStand():null") { [weak self] r, _ in
            guard let self else { return }; self.fernLaeuft = false
            if let t = r as? String, let o = (try? JSONSerialization.jsonObject(with: Data(t.utf8))) as? [String: Any] { self.fern.sende(o) } }
    }
    /// Rettungsweg am Fenster vorbei: Ist die Oberfläche kaputt, lässt sich trotzdem eine neue Version einspielen
    @MainActor func rette() async {
        let r = await updater.pruefe(); guard r["stand"] as? String == "neu", let v = r["version"] as? String else { return }
        if !testlauf {
            let a = NSAlert(); a.messageText = _t("TC Marker \(v) ist da", "TC Marker \(v) is available"); a.informativeText = _t("Beim Starten ist etwas schiefgegangen. Die neue Version behebt das vielleicht.", "Something went wrong while starting. The new version may fix it.")
            a.addButton(withTitle: _t("Jetzt aktualisieren", "Update now")); a.addButton(withTitle: _t("Nicht jetzt", "Not now")); if a.runModal() != .alertFirstButtonReturn { return } }
        do { try await updater.lade(); try updater.einspielen(); bereit = false; NSApp.terminate(nil) }
        catch { if !testlauf { let a = NSAlert(); a.messageText = _t("Update hat nicht geklappt", "Update failed"); a.informativeText = error.localizedDescription; a.runModal() } }
    }
    // MARK: Video. Fenster und NDI laufen nativ, die kleine Vorschau in der Oberfläche
    lazy var bildSpieler: VideoSpieler = { let s = VideoSpieler(); s.geladen = { [weak self] in self?.passeFensterAn() }; return s }(); let ndi = NDI()
    /// Nach dem Stopp gilt die Stelle der Audio-Uhr, bis die Oberfläche ihre meldet. Sonst blitzt die Startstelle auf.
    var standFrisch = true
    func videoTakt() {
        guard videoFenster != nil || ndi.an else { return }
        let u = ausgabe.zeit(), jetzt = CACurrentMediaTime(), d = { (k: String) in (self.videoStand[k] as? NSNumber)?.doubleValue ?? 0 }, pfad = videoStand["pfad"] as? String ?? ""
        let host = u.spielt ? MTC.sek(u.host) : jetzt, z = (u.spielt || !standFrisch ? u.zeit : d("pos")) + d("versatz"); if u.spielt { standFrisch = false }
        if videoFenster != nil { bildSpieler.lade(pfad); bildSpieler.fuehre(z, host: host, laeuft: u.spielt); (videoFenster?.contentView as? VideoAnsicht)?.ebene.isHidden = !bildSpieler.drin(z) }
        if ndi.an { ndi.spieler.lade(pfad); ndi.fuehre(z, host: host, laeuft: u.spielt) }
    }
    /// Fenster im Seitenverhältnis vom Video, so groß wie das Original oder wie es auf den Bildschirm passt
    func passeFensterAn() {
        guard let f = videoFenster, !f.styleMask.contains(.fullScreen) else { return }; let g = bildSpieler.groesse; guard g.width > 0, g.height > 0 else { f.title = bildSpieler.fehler.isEmpty ? "Video" : "Video, \(bildSpieler.fehler)"; return }
        f.title = "Video, \(Int(g.width)) × \(Int(g.height))"; if f.contentAspectRatio == g { return }; let s = (f.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800), sk = f.backingScaleFactor
        let k = min(1 / sk, s.width * 0.92 / g.width, (s.height * 0.92 - 30) / g.height), mitte = NSPoint(x: f.frame.midX, y: f.frame.midY)
        f.contentAspectRatio = g; f.setContentSize(NSSize(width: g.width * k, height: g.height * k)); f.setFrameOrigin(NSPoint(x: mitte.x - f.frame.width / 2, y: mitte.y - f.frame.height / 2)); f.title = "Video, \(Int(g.width)) × \(Int(g.height))"
    }
    func konfig() -> WKWebViewConfiguration {
        let k = WKWebViewConfiguration(); k.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "app"); k.userContentController.addUserScript(spracheSkript())
        k.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs"); k.preferences.inactiveSchedulingPolicy = .none; k.mediaTypesRequiringUserActionForPlayback = []; return k }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    func windowWillClose(_ n: Notification) { if n.object as? NSWindow == fenster { NSApp.terminate(nil) } else { videoFenster = nil; bildSpieler.lade(""); ereignis("videofenster", ["offen": false]) } }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        ausgabe.stop(); mtc.an = false
        // Eine Oberfläche, die nie fertig geladen hat, darf den letzten Stand nicht überschreiben
        if !bereit { return .terminateNow }
        web.evaluateJavaScript("typeof stand==='function'?stand():null") { [self] r, _ in if let t = r as? String { try? t.write(to: autosave, atomically: true, encoding: .utf8) }; NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater }
    /// Erst öffnen, wenn die Oberfläche den letzten Stand wiederhergestellt hat, sonst überschreibt der das Geöffnete
    func application(_ a: NSApplication, open urls: [URL]) {
        let warte = { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.application(a, open: urls) } }
        if web == nil || web.isLoading { return warte() }
        web.evaluateJavaScript("window.bereit===true") { r, _ in if r as? Bool == true { self.nimm(urls) } else { warte() } }
    }

    func ereignis(_ name: String, _ d: [String: Any] = [:]) {
        guard let j = try? JSONSerialization.data(withJSONObject: d), let t = String(data: j, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.ereignis&&ereignis('\(name)',\(t))") }

    // MARK: Dateien
    func nimm(_ urls: [URL]) {
        if let p = urls.first(where: { ["tcmarker", "cuemarker"].contains($0.pathExtension.lowercased()) }) { ereignis("oeffne", ["pfad": p.path]); return }
        let v = urls.filter { videoEndungen.contains($0.pathExtension.lowercased()) }; let l = songs(urls)
        if !l.isEmpty { ereignis("songs", ["songs": l]) }; if let v = v.first { ereignis("video", ["pfad": v.path, "neu": l.isEmpty]) } }
    /// Ordner mit Audiodateien = ein Song mit Stems. Einzelne Dateien = je ein Song.
    /// Dateien mit diesen Namen (klein, NFC) in Ordnern und Unterordnern suchen
    static func suche(_ orte: [String], _ namen: Set<String>) -> [String: Any] {
        let fm = FileManager.default, ende = Date().addingTimeInterval(60); var aus: [String] = [], dateien = 0, n = 0, voll = false
        func nimm(_ u: URL) { if namen.contains(u.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()) { aus.append(u.path) } }
        for o in orte { let u = URL(fileURLWithPath: o); var ordner: ObjCBool = false
            guard fm.fileExists(atPath: o, isDirectory: &ordner) else { continue }
            if !ordner.boolValue { dateien += 1; nimm(u); continue }
            guard let e = fm.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { continue }
            for case let d as URL in e { n += 1; if n % 500 == 0 && Date() > ende || aus.count > 20000 { voll = true; break }; nimm(d) } }
        return ["pfade": aus, "dateien": dateien, "voll": voll]
    }
    func songs(_ urls: [URL]) -> [[String: Any]] {
        var aus: [[String: Any]] = []; let fm = FileManager.default
        func ton(_ u: URL) -> Bool { tonEndungen.contains(u.pathExtension.lowercased()) && !u.lastPathComponent.hasPrefix("._") }
        func ordner(_ u: URL, _ tiefe: Int) {
            let k = (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            let t = k.filter(ton).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            if !t.isEmpty { aus.append(["name": u.lastPathComponent, "pfade": t.map { $0.path }]) }
            if tiefe < 4 { for d in k.filter({ $0.hasDirectoryPath }).sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) { ordner(d, tiefe + 1) } } }
        for u in urls { if u.hasDirectoryPath { ordner(u, 0) } else if ton(u) { aus.append(["name": u.deletingPathExtension().lastPathComponent, "pfade": [u.path]]) } }
        return aus }

    func menue() {
        let m = NSMenu()
        func unter(_ t: String, _ e: [(String, String, String, NSEvent.ModifierFlags)]) { let i = NSMenuItem(), u = NSMenu(title: t); for (n, k, id, mod) in e { if n == "-" { u.addItem(.separator()); continue }
            let it: NSMenuItem; if id.hasSuffix(":") { it = NSMenuItem(title: n, action: Selector(id), keyEquivalent: k) } else { it = NSMenuItem(title: n, action: #selector(menueWahl(_:)), keyEquivalent: k); it.representedObject = id; it.target = self }
            it.keyEquivalentModifierMask = mod; u.addItem(it) }; i.submenu = u; m.addItem(i) }
        let c: NSEvent.ModifierFlags = .command, cs: NSEvent.ModifierFlags = [.command, .shift]
        unter("TC Marker", [(_t("Über TC Marker", "About TC Marker"), "", "info", []), (_t("Nach Updates suchen …", "Check for Updates …"), "", "update", []), ("-", "", "", []), (_t("Einstellungen …", "Settings …"), ",", "einstellungen", c), ("-", "", "", []), (_t("TC Marker ausblenden", "Hide TC Marker"), "h", "hide:", c), (_t("TC Marker beenden", "Quit TC Marker"), "q", "terminate:", c)])
        unter(_t("Ablage", "File"), [(_t("Neues Projekt", "New Project"), "n", "neu", c), (_t("Projekt öffnen …", "Open Project …"), "o", "oeffnen", c), ("-", "", "", []), (_t("Sichern", "Save"), "s", "sichern", c), (_t("Sichern unter …", "Save As …"), "s", "sichernunter", cs), ("-", "", "", []), (_t("Songs laden …", "Load Songs …"), "l", "laden", c), (_t("Fehlende Dateien suchen …", "Find Missing Files …"), "", "fehlende", []), (_t("Import vom Pult …", "Import from Console …"), "i", "import", c), (_t("Export fürs Pult …", "Export for Console …"), "e", "export", c)])
        unter(_t("Bearbeiten", "Edit"), [(_t("Widerrufen", "Undo"), "z", "undo", c), (_t("Wiederholen", "Redo"), "z", "redo", cs), ("-", "", "", []), (_t("Ausschneiden", "Cut"), "x", "cut:", c), (_t("Kopieren", "Copy"), "c", "copy:", c), (_t("Einsetzen", "Paste"), "v", "paste:", c), (_t("Alles auswählen", "Select All"), "a", "selectAll:", c)])
        unter(_t("Fenster", "Window"), [(_t("Videofenster", "Video Window"), "v", "videofenster", [.command, .option]), (_t("Vollbild", "Full Screen"), "f", "toggleFullScreen:", [.command, .control]), (_t("Im Dock ablegen", "Minimize"), "m", "performMiniaturize:", c)])
        NSApp.mainMenu = m }
    @objc func menueWahl(_ s: NSMenuItem) { ereignis("menue", ["id": s.representedObject as? String ?? ""]) }

    // MARK: Brücke
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage, replyHandler antwort: @escaping (Any?, String?) -> Void) {
        guard let d = m.body as? [String: Any], let b = d["b"] as? String else { antwort(nil, "?"); return }
        let a = d["a"] as? [String: Any] ?? [:]
        func bg(_ f: @escaping () throws -> Any?) { arbeit.async { do { let r = try f(); DispatchQueue.main.async { antwort(r, nil) } } catch { DispatchQueue.main.async { antwort(nil, error.localizedDescription) } } } }
        func z(_ k: String, _ s: Double = 0) -> Double { (a[k] as? NSNumber)?.doubleValue ?? s }
        switch b {
        case "sprache": // Umschalten in den Einstellungen: merken, Menüs neu, Oberfläche neu laden
            sprache = a["s"] as? String == "en" ? "en" : "de"
            if !testlauf { UserDefaults.standard.set(sprache, forKey: "sprache"); UserDefaults.standard.set([sprache], forKey: "AppleLanguages") }
            menue(); antwort(nil, nil); seiten += 1
            web.configuration.userContentController.removeAllUserScripts(); web.configuration.userContentController.addUserScript(spracheSkript())
            DispatchQueue.main.async { self.oberflaecheLaden() }
        case "uhr": let u = ausgabe.zeit(), jetzt = MTC.sek(mach_absolute_time())
            antwort(["pos": u.spielt ? u.zeit + jetzt - MTC.sek(u.host) : u.zeit, "ms": Date().timeIntervalSince1970 * 1000, "spielt": u.spielt], nil)
        case "start":
            wach = wach ?? ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled], reason: _t("Wiedergabe", "Playback")); ausgabe.start(z("pos")); antwort(nil, nil)
        case "sprung": ausgabe.springe((a["bei"] as? NSNumber)?.doubleValue, z("nach"), von: z("von")); antwort(nil, nil)
        case "stop": ausgabe.stop(); if let w = wach { ProcessInfo.processInfo.endActivity(w); wach = nil }; antwort(nil, nil)
        case "gains": ausgabe.gains((a["g"] as? [NSNumber] ?? []).map { $0.floatValue }); antwort(nil, nil)
        case "timecode": // Framerate und Versatz des Songs, Schalter und Routing
            // In Live bleibt der Bildschirm an, auch in Pausen
            if a["live"] as? Bool ?? false { liveWach = liveWach ?? ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Live") } else if let w = liveWach { ProcessInfo.processInfo.endActivity(w); liveWach = nil }
            ausgabe.fps = Int(z("fps", 30)); ausgabe.versatz = z("versatz"); ausgabe.ltcAn = a["ltc"] as? Bool ?? false; ausgabe.ltcLink = a["ltcLink"] as? Bool ?? false; ausgabe.ltcKanal = Int(z("ltcKanal", 1)); ausgabe.musikKanal = Int(z("musikKanal")); ausgabe.ltcPegel = Float(pow(10, z("ltcPegel", -9) / 20)); ausgabe.lautstaerke = Float(z("lautstaerke", 1))
            mtc.fps = ausgabe.fps; mtc.versatz = ausgabe.versatz + z("mtcVersatz"); mtc.ziele = Set(a["mtcZiele"] as? [String] ?? []); mtc.an = a["mtc"] as? Bool ?? false; Nachlauf.sek = max(0, z("nachlauf"))
            if let g = a["geraet"] as? String, g != ausgabe.geraet || ausgabe.ltcLink && !ausgabe.offen { ausgabe.oeffne(g) }; antwort(["kanaele": ausgabe.kanaele], nil)
        case "geraete": let std = Ausgabe.standard(); antwort(["audio": Ausgabe.geraete().map { ["uid": $0.uid, "name": $0.name, "kanaele": $0.kanaele, "standard": $0.id == std] as [String: Any] }, "midi": MTC.liste(), "eingaenge": Ausgabe.geraete(kAudioDevicePropertyScopeInput).map { ["uid": $0.uid, "name": $0.name, "kanaele": $0.kanaele] as [String: Any] }], nil)
        case "ltcEin": ltcEin.waehle(a["uid"] as? String ?? ""); antwort(nil, nil)
        case "uhren": antwort(["mtc": mtcEin.stand(), "ltc": ltcEin.stand(), "mtcAus": mtc.an && mtc.laeuft, "kanaele": ausgabe.kanaele, "ms": Date().timeIntervalSince1970 * 1000], nil)
        case "dauern": // Länge der Dateien aus dem Dateikopf, ohne sie zu laden. 0, wenn eine fehlt
            let l = a["pfade"] as? [String] ?? []; DispatchQueue.global(qos: .userInitiated).async { let d = l.map { p -> Double in guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: p)) else { return 0 }; return Double(f.length) / f.fileFormat.sampleRate }; DispatchQueue.main.async { antwort(d, nil) } }
        case "gleichlauf": // Wo liegt der Song im Video?
            let st = aktiv, q = a["quellen"] as? [Int] ?? [], p = a["pfad"] as? String ?? "", dauer = z("dauer")
            langsam.async { do { let r = try App.gleichlauf(st, q, p, dauer); DispatchQueue.main.async { antwort(r, nil) } } catch { DispatchQueue.main.async { antwort(nil, error.localizedDescription) } } }
        case "ladeSong":
            ladung += 1; let nr = ladung, pfade = a["pfade"] as? [String] ?? [], g = (a["g"] as? [NSNumber] ?? []).map { $0.floatValue }, lage = App.lagen(a); ausgabe.setze(stems: [], gains: [], rate: ausgabe.rate)
            bg { [self] in
                var stems = [Stem?](repeating: nil, count: pfade.count), fehler = [String?](repeating: nil, count: pfade.count)
                for (i, p) in pfade.enumerated() { if nr != ladung { return nil }; do { stems[i] = try Stem(pfad: p) } catch { fehler[i] = error.localizedDescription } }
                var zahl: [Double: Int] = [:]; for s in stems { if let s { zahl[s.rate, default: 0] += 1 } }
                let rate = zahl.max { $0.value < $1.value }?.key ?? 44100
                for i in stems.indices { if let s = stems[i], s.rate != rate { do { stems[i] = try s.inRate(rate) } catch { stems[i] = nil; fehler[i] = error.localizedDescription } } }
                for (i, s) in stems.enumerated() where i < lage.count && lage[i].count == 3 { s?.lege(lage[i][0], lage[i][1], lage[i][2]) }
                var sp = [String](repeating: "", count: pfade.count); let sl = NSLock(), fest = stems
                DispatchQueue.concurrentPerform(iterations: pfade.count) { i in if nr == ladung, let s = fest[i] { let t = Data(s.spitzen()).base64EncodedString(); sl.lock(); sp[i] = t; sl.unlock() } }
                if nr != ladung { return nil }
                let da = stems.indices.filter { stems[$0] != nil }
                DispatchQueue.main.sync { if nr == ladung { aktiv = stems; ausgabe.setze(stems: da.map { stems[$0]! }, gains: da.map { $0 < g.count ? g[$0] : 1 }, rate: rate) } }
                return ["rate": rate, "dauer": stems.compactMap { $0.map { Double($0.frames) / $0.rate } }.max() ?? 0, "da": da,
                        "stems": pfade.indices.map { ["fehler": fehler[$0] as Any, "spitzen": sp[$0], "dauer": stems[$0].map { Double($0.frames) / $0.rate } ?? 0] as [String: Any] }] as [String: Any] }
        case "lage": ausgabe.lege(aktiv, App.lagen(a)); antwort(nil, nil)
        case "tonGleich": // Zwei Tracks übereinanderlegen: Wo liegt a in b? Beide in Dateizeit
            let st = aktiv, qa = a["a"] as? [Int] ?? [], qb = a["b"] as? [Int] ?? []
            langsam.async { do { let r = try App.tonGleich(st, qa, qb); DispatchQueue.main.async { antwort(r, nil) } } catch { DispatchQueue.main.async { antwort(nil, error.localizedDescription) } } }
        case "marker": let pf = a["pfade"] as? [String] ?? []; bg { MarkerLeser.alle(pf) }
        case "raster":
            let st = aktiv, tipp = z("tipp") > 0 ? z("tipp") : nil, ck = a["click"] as? Int, q = a["quellen"] as? [Int] ?? [], von = z("von"), bis = z("bis", 1e6)
            bg { var r: Analyse.Raster?
                if let ck, ck < st.count, let s = st[ck] { var t = tipp; if t == nil, let m = App.mischung(st, q, von, min(bis, von + 120)) { t = Analyse.ausMusik(m.0, fs: m.1, tipp: nil)?.bpm }; r = Analyse.ausClick(s.mono(von: Int(von * s.rate), bis: Int(min(bis, 36000) * s.rate)), fs: s.rate, tipp: t) }
                if r == nil, let m = App.mischung(st, q, von, bis) { r = Analyse.ausMusik(m.0, fs: m.1, tipp: tipp) }
                return r.map { ["bpm": $0.bpm, "start": $0.start + von, "quelle": $0.quelle] as [String: Any] } }
        case "finde":
            let st = aktiv, q = a["quellen"] as? [Int] ?? [], von = z("von"), bis = z("bis"), art = Schlag(rawValue: a["art"] as? String ?? "") ?? .alle
            // Mit 20 s Umgebung kennt die Erkennung den Klang vom Song auch bei kurzen Bereichen. Eigene Stems wie «Kick» brauchen keine Trennung.
            let teil = a["rein"] as? Bool == true ? nil : Schlagnetz.teile.firstIndex(of: art.rawValue), netz = teil == nil ? nil : Schlagnetz.fest, rand = netz == nil ? 1.0 : 20
            bg { let v = max(0, von - rand); guard let m = App.mischung(st, q, v, bis + rand) else { return [] }
                return (netz.map { $0.finde(m.0, fs: m.1, teil: teil!) } ?? Analyse.finde(m.0, fs: m.1, art: art == .tom && a["rein"] as? Bool == true ? .alle : art)).map { Treffer(t: $0.t + v, s: $0.s) }.filter { $0.t >= von - 0.02 && $0.t < bis - 0.005 }.map { [max(0, $0.t), $0.s] } }
        case "autosave": if let t = a["text"] as? String { try? t.write(to: autosave, atomically: true, encoding: .utf8) }; antwort(nil, nil)
        case "autosaveRetten":
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH-mm-ss"; let n = "\(_t("beschädigt", "damaged")) \(f.string(from: Date())).json"
            do { try FileManager.default.copyItem(at: autosave, to: autosave.deletingLastPathComponent().appendingPathComponent(n)); antwort(n, nil) } catch { antwort(nil, error.localizedDescription) }
        case "wiederherstellen": antwort(testlauf && !CommandLine.arguments.contains("--mit-stand") ? nil : try? String(contentsOf: autosave, encoding: .utf8), nil)
        case "titel": fenster.title = a["text"] as? String ?? "TC Marker"; fenster.isDocumentEdited = a["offen"] as? Bool ?? false; antwort(nil, nil)
        case "waehle":
            let p = NSOpenPanel(); p.canChooseDirectories = a["ordner"] as? Bool ?? false; p.canChooseFiles = a["dateien"] as? Bool ?? true; p.allowsMultipleSelection = a["mehrere"] as? Bool ?? false; p.message = a["text"] as? String ?? ""; p.prompt = a["knopf"] as? String ?? _t("Laden", "Load"); p.canCreateDirectories = true
            if let e = a["endungen"] as? [String] { p.allowedContentTypes = e.compactMap { UTType(filenameExtension: $0) } }
            if let o = a["start"] as? String { p.directoryURL = URL(fileURLWithPath: (o as NSString).expandingTildeInPath) }
            p.beginSheetModal(for: fenster) { [self] r in antwort(r == .OK ? (a["alsSongs"] as? Bool == true ? songs(p.urls) as Any : p.urls.map { $0.path } as Any) : nil, nil) }
        case "fenster" where testlauf: fenster.setContentSize(NSSize(width: z("b", 1440), height: z("h", 860))); antwort(nil, nil)
        case "ordnerTest" where testlauf: antwort(songs([URL(fileURLWithPath: a["pfad"] as? String ?? "", isDirectory: true)]), nil)
        case "sicherePfad":
            let p = NSSavePanel(); p.nameFieldStringValue = a["name"] as? String ?? ""; p.canCreateDirectories = true; if let t = UTType(filenameExtension: (p.nameFieldStringValue as NSString).pathExtension == "cuemarker" ? "cuemarker" : "tcmarker") { p.allowedContentTypes = [t] }
            p.beginSheetModal(for: fenster) { r in antwort(r == .OK ? p.url?.path : nil, nil) }
        case "lies": do { let d = try Data(contentsOf: URL(fileURLWithPath: a["pfad"] as? String ?? "")); antwort(String(data: d, encoding: .utf8) ?? String(data: d, encoding: .utf16) ?? String(data: d, encoding: .isoLatin1), nil) } catch { antwort(nil, _t("Datei lässt sich nicht lesen: ", "Cannot read the file: ") + error.localizedDescription) }
        case "schreibe": // mehrere Dateien in einen Ordner
            do { let o = ((a["ordner"] as? String ?? "") as NSString).expandingTildeInPath; try FileManager.default.createDirectory(atPath: o, withIntermediateDirectories: true)
                for f in a["dateien"] as? [[String: String]] ?? [] { try (f["text"] ?? "").write(toFile: (o as NSString).appendingPathComponent(f["name"] ?? "x"), atomically: true, encoding: .utf8) }; antwort(o, nil) } catch { antwort(nil, _t("Schreiben fehlgeschlagen: ", "Writing failed: ") + error.localizedDescription) }
        case "gibts": antwort(FileManager.default.fileExists(atPath: ((a["pfad"] as? String ?? "") as NSString).expandingTildeInPath), nil)
        case "gibtsAlle": let l = a["pfade"] as? [String] ?? []
            DispatchQueue.global(qos: .userInitiated).async { let da = l.filter { FileManager.default.fileExists(atPath: ($0 as NSString).expandingTildeInPath) }; DispatchQueue.main.async { antwort(da, nil) } }
        case "suche": let orte = a["orte"] as? [String] ?? [], namen = Set(a["namen"] as? [String] ?? [])
            DispatchQueue.global(qos: .userInitiated).async { let r = App.suche(orte, namen); DispatchQueue.main.async { antwort(r, nil) } }
        case "zeige": NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: a["pfad"] as? String ?? "")]); antwort(nil, nil)
        case "frage":
            let al = NSAlert(); al.messageText = a["titel"] as? String ?? ""; al.informativeText = a["text"] as? String ?? ""; for k in a["knoepfe"] as? [String] ?? ["OK"] { al.addButton(withTitle: k) }
            al.beginSheetModal(for: fenster) { r in antwort(r.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue, nil) }
        case "videoStand": videoStand = a; standFrisch = true; antwort(nil, nil)
        case "videoHol": antwort(videoStand, nil)
        case "videoFenster":
            if let v = videoFenster { v.close(); antwort(false, nil); return }
            let v = VideoAnsicht(bildSpieler.player), f = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            f.title = "Video"; f.appearance = NSAppearance(named: .darkAqua); f.backgroundColor = .black; f.contentView = v; f.isReleasedWhenClosed = false; f.delegate = self; f.collectionBehavior = [.fullScreenPrimary]; f.minSize = NSSize(width: 320, height: 120)
            videoFenster = f; videoTakt(); passeFensterAn(); f.center(); if testlauf { f.orderBack(nil) } else { f.makeKeyAndOrderFront(nil) }; antwort(true, nil)
        case "ndi": ndi.stelleNetz(name: a["name"] as? String ?? "", gruppen: a["gruppen"] as? String ?? "", netz: a["netz"] as? String ?? ""); ndi.schalte(a["an"] as? Bool ?? false, anteil: z("anteil", 1), breite: z("breite"), jedes: Int(z("jedes", 1)), versatz: z("versatz")); antwort(ndi.stand(), nil)
        case "fern":
            fern.stelle(art: a["an"] as? String ?? "aus", netz: a["netz"] as? String ?? "", port: Int(z("port", 9010)), nur: a["nur"] as? String ?? "")
            // Solange ferngesteuert wird, soll macOS die App nicht schlafen legen
            if (a["an"] as? String ?? "aus") != "aus" { fernWach = fernWach ?? ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: _t("Fernsteuerung", "Remote control")) } else if let w = fernWach { ProcessInfo.processInfo.endActivity(w); fernWach = nil }
            antwort(fern.status(), nil)
        case "fernInfo": antwort(fern.status(), nil)
        case "seitenSpeichern":
            do { let von = ui.appendingPathComponent(_t("companion-seiten/de", "companion-seiten/en")), fm = FileManager.default
                let dateien = try fm.contentsOfDirectory(atPath: von.path).filter { $0.hasSuffix(".companionconfig") }.sorted()
                if testlauf { antwort(dateien, nil); return }
                let nach = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent(_t("TC Marker Companion-Seiten", "TC Marker Companion pages"))
                try fm.createDirectory(at: nach, withIntermediateDirectories: true)
                for d in dateien { let z = nach.appendingPathComponent(d); try? fm.removeItem(at: z); try fm.copyItem(at: von.appendingPathComponent(d), to: z) }
                NSWorkspace.shared.activateFileViewerSelecting([nach]); antwort(dateien, nil) }
            catch { antwort(nil, _t("Die Seiten ließen sich nicht speichern: ", "Could not save the pages: ") + error.localizedDescription) }
        case "modulSpeichern":
            do { let von = ui.appendingPathComponent("companion-tcmarker.tgz"), fm = FileManager.default
                let nach = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent("TC Marker Companion-Modul.tgz")
                if testlauf { antwort(fm.fileExists(atPath: von.path), nil); return }
                try? fm.removeItem(at: nach); try fm.copyItem(at: von, to: nach); NSWorkspace.shared.activateFileViewerSelecting([nach]); antwort(true, nil) }
            catch { antwort(nil, _t("Das Modul ließ sich nicht speichern: ", "Could not save the module: ") + error.localizedDescription) }
        case "last": antwort(last.stand(), nil)
        case "info": let v = ProcessInfo.processInfo.operatingSystemVersion, i = Bundle.main.infoDictionary ?? [:]; var g = utsname(); uname(&g); let art = withUnsafeBytes(of: &g.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            antwort(["version": i["CFBundleShortVersionString"] as? String ?? "?", "build": i["CFBundleVersion"] as? String ?? "?", "system": "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : ""), "rechner": art, "ndi": ndi.version], nil)
        case "bereit": bereit = true; try? FileManager.default.removeItem(at: startMerker); antwort(nil, nil)
        case "updatePruefe": Task { let r = await updater.pruefe(); DispatchQueue.main.async { antwort(r, nil) } }
        case "updateLade": Task { do { try await updater.lade(); DispatchQueue.main.async { antwort(true, nil) } } catch { DispatchQueue.main.async { antwort(nil, error.localizedDescription) } } }
        case "updateEinspielen": Task { @MainActor in do { try updater.einspielen(); antwort(true, nil); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) } } catch { antwort(nil, error.localizedDescription) } }
        case "githubStand": Task { @MainActor in antwort(updater.stand(), nil) }
        case "githubAnmelden": Task { do { let r = try await updater.anmelden(); DispatchQueue.main.async { antwort(r, nil) } } catch { DispatchQueue.main.async { antwort(nil, error.localizedDescription) } } }
        case "fehlerMelden": var u = URLComponents(string: "https://github.com/\(Updater.repo)/issues/new")!; u.queryItems = [URLQueryItem(name: "body", value: a["text"] as? String ?? "")]
            if !testlauf, let z = u.url { NSWorkspace.shared.open(z) }; antwort(u.url?.absoluteString, nil)
        case "githubOeffnen": Task { @MainActor in updater.seiteOeffnen(); antwort(nil, nil) }
        case "githubAbbrechen": Task { @MainActor in updater.abbrechen(); antwort(nil, nil) }
        case "githubAbmelden": Task { @MainActor in updater.abmelden(); antwort(nil, nil) }
        case "kopiere": NSPasteboard.general.clearContents(); NSPasteboard.general.setString(a["text"] as? String ?? "", forType: .string); antwort(nil, nil)
        case "ndiStand": antwort(ndi.stand(), nil)
        default: antwort(nil, _t("Unbekannter Befehl ", "Unknown command ") + b) }
    }
    var aktiv: [Stem?] = []
    static func gleichlauf(_ st: [Stem?], _ q: [Int], _ pfad: String, _ dauer: Double) throws -> [String: Any] {
        guard let r = q.compactMap({ $0 < st.count ? st[$0]?.rate : nil }).first else { throw Fehler(_t("Der Song hat keinen Ton zum Vergleichen", "The song has no audio to compare")) }
        let teiler = max(1, Int((r / 12000).rounded())), fs = r / Double(teiler)
        guard let v = try Gleichlauf.videoTon(pfad, fs: fs) else { return ["ton": false] }
        guard let m = mischung(st, q, 0, dauer) else { throw Fehler(_t("Der Song hat keinen Ton zum Vergleichen", "The song has no audio to compare")) }
        guard let e = Gleichlauf.finde(song: Gleichlauf.kleiner(m.0, teiler), video: v, fs: fs) else { return ["ton": true, "gefunden": false] }
        return ["ton": true, "gefunden": true, "versatz": e.versatz, "eindeutig": e.eindeutig, "genau": e.genau, "drift": e.drift, "andere": e.andere, "dauer": Double(v.count) / fs] }
    static func lagen(_ a: [String: Any]) -> [[Double]] { (a["lage"] as? [[NSNumber]] ?? []).map { $0.map { $0.doubleValue } } }
    static func tonGleich(_ st: [Stem?], _ qa: [Int], _ qb: [Int]) throws -> [String: Any] {
        func summe(_ q: [Int]) throws -> ([Float], Double) { var x: [Float] = [], r = 0.0
            for i in q { guard i >= 0, i < st.count, let s = st[i] else { continue }; let m = s.roh(); r = s.rate; if m.count > x.count { x += [Float](repeating: 0, count: m.count - x.count) }; for k in m.indices { x[k] += m[k] } }
            if x.isEmpty { throw Fehler(_t("Der Track hat keinen Ton zum Vergleichen", "The track has no audio to compare")) }; return (x, r) }
        let (a, r) = try summe(qa), (b, _) = try summe(qb), t = max(1, Int((r / 12000).rounded())), fs = r / Double(t)
        guard let e = Gleichlauf.finde(song: Gleichlauf.kleiner(a, t), video: Gleichlauf.kleiner(b, t), fs: fs) else { return ["gefunden": false] }
        return ["gefunden": true, "versatz": e.versatz, "eindeutig": e.eindeutig, "genau": e.genau, "drift": e.drift, "andere": e.andere] }
    static func mischung(_ st: [Stem?], _ q: [Int], _ von: Double, _ bis: Double) -> ([Float], Double)? {
        let s = q.compactMap { $0 < st.count ? st[$0] : nil }; guard let f = s.first else { return nil }
        let a = Int(max(0, von) * f.rate), e = Int(min(bis, 36000) * f.rate); var x: [Float] = []
        for t in s { let m = t.mono(von: a, bis: e); if m.count > x.count { x += [Float](repeating: 0, count: m.count - x.count) }; for i in m.indices { x[i] += m[i] } }
        return x.isEmpty ? nil : (x, f.rate) }

    // MARK: Testlauf: --test script.js bild-präfix
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        guard testlauf, w == web, let i = CommandLine.arguments.firstIndex(of: "--test"), CommandLine.arguments.count > i + 2 else { return }
        let js = (try? String(contentsOfFile: CommandLine.arguments[i + 1], encoding: .utf8)) ?? "", praefix = CommandLine.arguments[i + 2]
        if !bildDa { bildDa = true; web.configuration.userContentController.addScriptMessageHandler(Bild(web, praefix), contentWorld: .page, name: "bild") }
        // Lädt ein Test die Oberfläche neu (Sprache umschalten), läuft das Skript auf der neuen Seite noch einmal
        let nr = seiten
        web.callAsyncJavaScript(js, in: nil, in: .page) { r in if nr != self.seiten { return }; switch r { case .success(let v): print(v); case .failure(let e): print("FEHLER", (e as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? e) }; fflush(stdout); exit(0) }
    }
}
final class Bild: NSObject, WKScriptMessageHandlerWithReply { let w: WKWebView, p: String; init(_ w: WKWebView, _ p: String) { self.w = w; self.p = p }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage, replyHandler a: @escaping (Any?, String?) -> Void) {
        w.takeSnapshot(with: nil) { b, e in if let t = b?.tiffRepresentation, let r = NSBitmapImageRep(data: t), let d = r.representation(using: .png, properties: [:]) { try? d.write(to: URL(fileURLWithPath: self.p + "\(m.body).png")) }; a(nil, e?.localizedDescription) } } }

if CommandLine.arguments.contains("--selbsttest") { selbsttest(); exit(0) }
let app = NSApplication.shared, delegat = App(); app.delegate = delegat; app.setActivationPolicy(.regular); app.run()
