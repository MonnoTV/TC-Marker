import AVFoundation
import Cocoa

/// Schickt das Video als NDI-Quelle «TC Marker» ins Netz. Die NDI-Bibliothek liegt nicht bei, sie kommt aus den NDI Tools oder aus Capture.
final class NDI {
    private struct Anlage { var name: UnsafePointer<CChar>?, gruppen: UnsafePointer<CChar>?, taktBild: Bool, taktTon: Bool }
    private struct Bild { var b: Int32, h: Int32, format: UInt32, zaehler: Int32, nenner: Int32, seite: Float, art: Int32, zeitcode: Int64, daten: UnsafeMutableRawPointer?, zeile: Int32, meta: UnsafePointer<CChar>?, stempel: Int64 }
    private typealias FInit = @convention(c) () -> Bool
    private typealias FNeu = @convention(c) (UnsafeRawPointer?) -> OpaquePointer?
    private typealias FWeg = @convention(c) (OpaquePointer?) -> Void
    private typealias FBild = @convention(c) (OpaquePointer?, UnsafeRawPointer?) -> Void
    private typealias FZahl = @convention(c) (OpaquePointer?, UInt32) -> Int32
    private var lib: UnsafeMutableRawPointer?, weg: FWeg?, bild: FBild?, zahl: FZahl?, sender: OpaquePointer?
    private let q = DispatchQueue(label: "ndi", qos: .userInteractive); private var uhr: DispatchSourceTimer?, letztes: CVPixelBuffer?, schwarz: CVPixelBuffer?
    private var zeigen = false, output: AVPlayerItemVideoOutput?, fps = 25.0, zaehler = 0, seit = 0.0, istFps = 0.0, verbunden = 0
    private(set) var fehler = "", an = false; private var anteil = 1.0, breite = 0.0, jedes = 1 // Größe als Anteil oder höchste Breite (0 = egal), nur jedes n-te Bild
    private(set) lazy var spieler: VideoSpieler = { let s = VideoSpieler(bilder: { [weak self] g in let z = self?.ziel(g) ?? g; return [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_422YpCbCr8, kCVPixelBufferWidthKey as String: Int(z.width), kCVPixelBufferHeightKey as String: Int(z.height), kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]] }); s.geladen = { [weak self] in self?.neu() }; return s }()

    static func suche() -> [String] {
        let f = FileManager.default; var l = [Bundle.main.privateFrameworksPath.map { $0 + "/libndi.dylib" } ?? "", "/usr/local/lib/libndi.dylib", "/Library/NDI SDK for Apple/lib/macOS/libndi.dylib"]
        for a in (try? f.contentsOfDirectory(atPath: "/Applications"))?.sorted().reversed() ?? [] where a.hasPrefix("NDI ") || a.hasPrefix("Capture ") { l.append("/Applications/\(a)/Contents/Frameworks/libndi.dylib") }
        return l.filter { f.fileExists(atPath: $0) }
    }
    /// Version der gefundenen NDI-Bibliothek, leer ohne NDI
    var version: String { if lib == nil { for p in NDI.suche() { if let h = dlopen(p, RTLD_NOW | RTLD_LOCAL) { lib = h; break } } }; guard let h = lib, let f = dlsym(h, "NDIlib_version"), let c = unsafeBitCast(f, to: (@convention(c) () -> UnsafePointer<CChar>?).self)() else { return "" }; return String(cString: c) }
    private func ziel(_ g: CGSize) -> CGSize { let f = min(1, anteil, breite > 0 ? breite / max(1, g.width) : 1); return CGSize(width: max(2, (g.width * f / 2).rounded() * 2), height: max(2, (g.height * f / 2).rounded() * 2)) }

    func schalte(_ ein: Bool, anteil a: Double, breite b: Double, jedes j: Int, versatz: Double) {
        spieler.vorlauf = versatz; let andere = a != anteil || b != breite, takt = max(1, j) != jedes; anteil = a; breite = b; jedes = max(1, j)
        if ein == an { if ein && andere { spieler.lade(spieler.pfad, neu: true) } else if ein && takt { neu() }; return }
        if !ein { an = false; uhr?.cancel(); uhr = nil; spieler.lade(""); q.sync { if let s = sender { weg?(s) }; sender = nil; letztes = nil; schwarz = nil; output = nil; verbunden = 0; istFps = 0 }; return }
        if lib == nil { for p in NDI.suche() { if let h = dlopen(p, RTLD_NOW | RTLD_LOCAL) { lib = h; break } } }
        guard let h = lib, let a = dlsym(h, "NDIlib_initialize"), let b = dlsym(h, "NDIlib_send_create"), let c = dlsym(h, "NDIlib_send_destroy"), let d = dlsym(h, "NDIlib_send_send_video_v2"), let e = dlsym(h, "NDIlib_send_get_no_connections")
        else { fehler = _t("Dafür braucht es die kostenlosen NDI Tools von ndi.video", "This needs the free NDI Tools from ndi.video"); return }
        guard unsafeBitCast(a, to: FInit.self)() else { fehler = _t("NDI startet auf diesem Mac nicht", "NDI does not start on this Mac"); return }
        weg = unsafeBitCast(c, to: FWeg.self); bild = unsafeBitCast(d, to: FBild.self); zahl = unsafeBitCast(e, to: FZahl.self)
        let name = strdup("TC Marker")!; defer { free(name) }; var an1 = Anlage(name: UnsafePointer(name), gruppen: nil, taktBild: false, taktTon: false)
        sender = withUnsafePointer(to: &an1) { unsafeBitCast(b, to: FNeu.self)($0) }
        guard sender != nil else { fehler = _t("Die NDI-Quelle lässt sich nicht anlegen. Läuft TC Marker schon einmal?", "Cannot create the NDI source. Is TC Marker already running?"); return }
        fehler = ""; an = true; neu()
    }
    /// Nach dem Laden eines Videos: Takt und Bildgröße übernehmen
    private func neu() {
        guard an else { return }; let leer = spieler.groesse == .zero, g = ziel(leer ? CGSize(width: 1280, height: 720) : spieler.groesse), o = spieler.output, r = (leer ? 25 : spieler.fps) / Double(jedes)
        q.async { self.output = o; self.fps = r; self.letztes = nil; self.schwarz = NDI.schwarz(Int(g.width), Int(g.height)); self.zaehler = 0; self.seit = CACurrentMediaTime() }
        uhr?.cancel(); let t = DispatchSource.makeTimerSource(flags: .strict, queue: q); t.schedule(deadline: .now(), repeating: 1 / r, leeway: .milliseconds(1)); t.setEventHandler { [weak self] in self?.takt() }; t.resume(); uhr = t
    }
    func fuehre(_ z: Double, host: Double, laeuft: Bool) { guard an else { return }; spieler.fuehre(z, host: host, laeuft: laeuft); let d = spieler.drin(z); q.async { self.zeigen = d } }

    private static func schwarz(_ b: Int, _ h: Int) -> CVPixelBuffer? {
        var p: CVPixelBuffer?; CVPixelBufferCreate(nil, b, h, kCVPixelFormatType_422YpCbCr8, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &p); guard let p else { return nil }
        CVPixelBufferLockBaseAddress(p, []); defer { CVPixelBufferUnlockBaseAddress(p, []) }; var m: UInt32 = 0x10801080; memset_pattern4(CVPixelBufferGetBaseAddress(p)!, &m, CVPixelBufferGetBytesPerRow(p) * h); return p
    }
    private func takt() {
        guard let s = sender else { return }
        if let o = output { let t = o.itemTime(forHostTime: CACurrentMediaTime()); if o.hasNewPixelBuffer(forItemTime: t) || letztes == nil, let p = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) { letztes = p } }
        guard let p = zeigen ? letztes ?? schwarz : schwarz else { return }
        CVPixelBufferLockBaseAddress(p, .readOnly); let r = NDI.rate(fps)
        var f = Bild(b: Int32(CVPixelBufferGetWidth(p)), h: Int32(CVPixelBufferGetHeight(p)), format: 0x59565955, zaehler: r.0, nenner: r.1, seite: 0, art: 1, zeitcode: Int64.max, daten: CVPixelBufferGetBaseAddress(p), zeile: Int32(CVPixelBufferGetBytesPerRow(p)), meta: nil, stempel: 0)
        withUnsafePointer(to: &f) { bild?(s, $0) }; CVPixelBufferUnlockBaseAddress(p, .readOnly)
        zaehler += 1; let n = CACurrentMediaTime(); if n - seit >= 1 { istFps = Double(zaehler) / (n - seit); zaehler = 0; seit = n; verbunden = Int(zahl?(s, 0) ?? 0) }
    }
    static func rate(_ f: Double) -> (Int32, Int32) { let g = f.rounded(); return abs(f - g) < 0.005 ? (Int32(g) * 1000, 1000) : abs(f - g * 1000 / 1001) < 0.005 ? (Int32(g) * 1000, 1001) : (Int32((f * 1000).rounded()), 1000) }
    func stand() -> [String: Any] { q.sync { ["an": an, "fehler": fehler.isEmpty ? spieler.fehler : fehler, "verbunden": verbunden, "fps": istFps, "breite": schwarz.map { CVPixelBufferGetWidth($0) } ?? 0, "hoehe": schwarz.map { CVPixelBufferGetHeight($0) } ?? 0, "video": !spieler.pfad.isEmpty, "vb": Int(spieler.groesse.width), "vh": Int(spieler.groesse.height), "vfps": spieler.fps] } }
}
