import Foundation
import AVFoundation
import CoreAudio
import CoreMIDI

/// Ein Timecode-Wert. `fps` ist die Zählweise (24, 25, 30), `df` Drop Frame.
struct TC { var h = 0, m = 0, s = 0, f = 0, fps = 30, df = false
    var gueltig: Bool { h < 24 && m < 60 && s < 60 && f < fps }
    /// n Frames weiter. Drop Frame lässt :00 und :01 in jeder Minute aus, außer in jeder zehnten.
    func plus(_ n: Int) -> TC {
        let min = h * 60 + m; var x = (min * 60 + s) * fps + f; if df { x -= 2 * (min - min / 10) }; x += n
        let tag = df ? 2589408 : 86400 * fps; x = ((x % tag) + tag) % tag
        if df { let d = x / 17982, r = x % 17982; x += 18 * d + (r > 1 ? 2 * ((r - 2) / 1798) : 0) }
        return TC(h: x / fps / 3600, m: x / fps / 60 % 60, s: x / fps % 60, f: x % fps, fps: fps, df: df) }
    /// Fortlaufende Nummer im Tag, `plus` auf 00:00:00:00 ist die Umkehrung
    var nummer: Int { let min = h * 60 + m; return (min * 60 + s) * fps + f - (df ? 2 * (min - min / 10) : 0) }
    /// Sekunden seit Mitternacht, `x` Frames weiter, mit Bruchteil. Für Live, wo ganze Frames zu grob sind
    /// Drop Frame läuft mit der echten Zeit, die ausgelassenen Nummern dürfen darum keinen Sprung machen
    func sekunden(_ x: Double) -> Double { if df { return (Double(nummer) + x) * 1001 / 30000 }; let g = x.rounded(.down), t = plus(Int(g)); return Double(t.h * 3600 + t.m * 60 + t.s) + (Double(t.f) + x - g) / Double(fps) }
    func gleich(_ t: TC) -> Bool { h == t.h && m == t.m && s == t.s && f == t.f }
    var text: String { String(format: "%02d:%02d:%02d%@%02d", h, m, s, df ? ";" : ":", f) }
}
/// Name der gemessenen Framerate
func rateName(_ r: Double, df: Bool) -> String { let a = [23.976, 24, 25, 29.97, 30]; let b = a.min { abs($0 - r) < abs($1 - r) }!; return (b == 23.976 ? "23,98" : b == 29.97 ? "29,97" : String(Int(b))) + (df ? " df" : "") }

// MARK: - LTC durchreichen
/// Macht aus dem gelesenen LTC wieder ein sauberes Signal. Läuft frei mit dem Tempo vom Eingang und zieht nur sanft nach, darum zittert nichts.
struct Weitergabe {
    /// `wann`: Moment, an dem das Frame `tc` zu Ende war. `bis`: so lange gilt es ohne neues Signal
    struct Quelle { var tc: TC, wann: Double, rate: Double, bis: Double }
    private(set) var an = false, tc = TC(); private var n0 = 0.0, t0 = 0.0, rate = 30.0, letzte = -1.0
    mutating func nimm(_ q: Quelle?, jetzt: Double) {
        guard let q, jetzt < q.bis, q.rate > 20 else { an = false; letzte = -1; return }
        if q.wann == letzte { return }; letzte = q.wann; let soll = Double(q.tc.nummer + 1), ist = n0 + (q.wann - t0) * rate, ab = soll - ist
        if !an || abs(ab) > 0.5 || tc.fps != q.tc.fps || tc.df != q.tc.df { n0 = soll } else { n0 = ist + ab * 0.1 }
        t0 = q.wann; rate = q.rate; tc = q.tc; an = true }
    func stelle(_ t: Double) -> Double { n0 + (t - t0) * rate }
    func frame(_ n: Int) -> TC { TC(fps: tc.fps, df: tc.df).plus(n) }
}

// MARK: - LTC lesen
/// Liest LTC aus einem Kanal. Läuft im Audio-Thread, legt keinen Speicher an.
struct LTCLeser {
    private var hoch = false, seit = 0.0, spitze: Float = 0, halb = false, bit = 20.0, alt: Float = 0
    private var daten: UInt64 = 0, sync: UInt16 = 0, zaehler = 0.0, letzter = -1.0, dauer = 0.0, anz = 0, vorher = TC()
    private var rate = 48000.0
    var pegel: Float = 0, tc = TC(), frames = 0, fps = 0.0, sample = 0.0
    init(rate r: Double) { rate = r; bit = r / 2160 }
    /// gibt true zurück, wenn ein ganzes Frame angekommen ist
    mutating func nimm(_ x: Float) -> Bool {
        zaehler += 1; seit += 1; spitze = max(abs(x), spitze * 0.9995); let grenze = max(0.003, spitze * 0.25); var neu = false; pegel = spitze
        if hoch ? x < -grenze : x > grenze { hoch.toggle()
            let d = seit; seit = 0
            if d > bit * 3 { halb = false; sync = 0 }
            else if d < bit * 0.75 { if halb { halb = false; neu = schiebe(true) } else { halb = true }; bit += (d * 2 - bit) * 0.01 }
            else { if halb { halb = false; sync = 0 }; neu = schiebe(false); bit += (d - bit) * 0.02 }
            bit = min(rate / 1500, max(rate / 3000, bit)) }
        return neu
    }
    private mutating func schiebe(_ b: Bool) -> Bool {
        daten = daten >> 1 | UInt64(sync & 1) << 63; sync = sync >> 1 | (b ? 0x8000 : 0); guard sync == 0xBFFC else { return false }
        func w(_ a: Int, _ n: Int) -> Int { Int(truncatingIfNeeded: daten >> UInt64(a)) & ((1 << n) - 1) }
        let e0 = w(0, 4), e1 = w(16, 4), e2 = w(32, 4), e3 = w(48, 4); if e0 > 9 || e1 > 9 || e2 > 9 || e3 > 9 { return false }
        let d = zaehler - letzter; if letzter > 0 && d < rate / 20 && d > rate / 35 { if anz < 60 { anz += 1 }; dauer += (d - dauer) / Double(anz) } else { anz = 0; dauer = 0 }; letzter = zaehler
        let r = dauer > 0 ? rate / dauer : rate / (bit * 80); fps = r
        let t = TC(h: e3 + 10 * w(56, 2), m: e2 + 10 * w(40, 3), s: e1 + 10 * w(24, 3), f: e0 + 10 * w(8, 2), fps: r < 24.5 ? 24 : r < 27 ? 25 : 30, df: w(10, 1) == 1 && r > 27)
        // Erst glauben, wenn zwei Frames aufeinander folgen
        var q = t; q.fps = max(t.fps, t.f + 1); let folgt = vorher.plus(1).gleich(t) || (vorher.f >= 23 && t.f <= 2 && vorher.s != t.s); vorher = t; guard q.gueltig, folgt else { return false }
        tc = t; frames += 1; sample = zaehler; return true
    }
}

/// After Roll: Reißt der Timecode ab, läuft die Uhr so lange weiter und bleibt dann stehen. Jede Quelle merkt sich den Wert, der beim letzten Signal galt.
enum Nachlauf {
    static var sek = 0.0
    static func lage(_ alter: Double, _ nach: Double, da: Bool) -> (rollt: Bool, rest: Double) { !da && alter < nach ? (true, nach - alter) : (false, 0) }
}

final class LTCEin {
    private var geraet: AudioDeviceID = 0, proc: AudioDeviceIOProcID?, rate = 48000.0, letztePruefung = 0.0
    private(set) var uid = "", fehler = "", kanaele = 0
    private let sperre = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    private var leser = UnsafeMutablePointer<LTCLeser>.allocate(capacity: 64), n = 0
    private var gefunden = -1, wann: UInt64 = 0, tc = TC(), fps = 0.0, pegel: Float = 0, puffer: UInt64 = 0, nach = 0.0
    init() { sperre.initialize(to: os_unfair_lock()); leser.initialize(repeating: LTCLeser(rate: 48000), count: 64) }

    func waehle(_ u: String) { if u == uid && (proc != nil || u.isEmpty) { return }; schliesse(); uid = u; fehler = ""; if u.isEmpty { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: oeffne()
        case .notDetermined: fehler = _t("Warte auf die Freigabe von macOS", "Waiting for permission from macOS"); AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { if ok { self.fehler = ""; self.oeffne() } else { self.fehler = Self.verboten } } }
        default: fehler = Self.verboten }
    }
    static let verboten = _t("macOS sperrt den Eingang. Freigeben unter Systemeinstellungen, Datenschutz, Mikrofon", "macOS blocks the input. Allow it in System Settings, Privacy, Microphone")
    private func schliesse(merken: Bool = false) { if let p = proc { AudioDeviceStop(geraet, p); AudioDeviceDestroyIOProcID(geraet, p) }; proc = nil; os_unfair_lock_lock(sperre); if !merken { gefunden = -1; wann = 0 }; pegel = 0; puffer = 0; os_unfair_lock_unlock(sperre) }
    private static func nennrate(_ d: AudioDeviceID) -> Double { var r = 0.0, a = Ausgabe.prop(d, kAudioDevicePropertyNominalSampleRate), n: UInt32 = 8; AudioObjectGetPropertyData(d, &a, 0, nil, &n, &r); return r }
    private func oeffne() {
        guard !uid.isEmpty, proc == nil else { return }
        guard let g = Ausgabe.geraete(kAudioDevicePropertyScopeInput).first(where: { $0.uid == uid }) else { fehler = _t("Gerät nicht angeschlossen", "Device not connected"); return }
        geraet = g.id; kanaele = min(64, g.kanaele); rate = Self.nennrate(g.id); n = kanaele; for i in 0..<64 { leser[i] = LTCLeser(rate: rate) }
        let ok = AudioDeviceCreateIOProcIDWithBlock(&proc, g.id, nil) { [unowned self] _, ein, zeit, _, _ in self.lies(ein, zeit.pointee.mHostTime) }
        guard ok == noErr, let p = proc, AudioDeviceStart(g.id, p) == noErr else { if let p = proc { AudioDeviceDestroyIOProcID(g.id, p) }; proc = nil; fehler = _t("Eingang lässt sich nicht öffnen", "Cannot open the input"); return }
        fehler = "" }
    private func lies(_ ein: UnsafePointer<AudioBufferList>, _ host: UInt64) {
        var k = 0, laut: Float = 0; let l = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: ein)); os_unfair_lock_lock(sperre); defer { os_unfair_lock_unlock(sperre) }
        puffer = host
        for b in l { let c = Int(b.mNumberChannels); guard c > 0, let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }; let m = Int(b.mDataByteSize) / 4 / c
            for j in 0..<c where k + j < n { let q = k + j; for i in 0..<m where leser[q].nimm(d[i * c + j]) {
                if gefunden < 0 || gefunden == q || MTC.sek(host) - MTC.sek(wann) > 0.5 { gefunden = q; tc = leser[q].tc; fps = leser[q].fps; nach = Nachlauf.sek; wann = host + MTC.host(Double(i) / rate) } }; laut = max(laut, leser[q].pegel) }
            k += c }
        pegel = laut }
    /// Für die Weitergabe an LTC raus, wird im Audio-Thread gefragt
    func quelle() -> Weitergabe.Quelle? { os_unfair_lock_lock(sperre); defer { os_unfair_lock_unlock(sperre) }; return gefunden < 0 ? nil : .init(tc: tc, wann: MTC.sek(wann), rate: fps, bis: MTC.sek(wann) + max(0.25, nach)) }
    /// für den Selbsttest
    func test(_ x: [[Float]], rate r: Double) { rate = r; n = x.count; for i in 0..<64 { leser[i] = LTCLeser(rate: r) }
        let l = AudioBufferList.allocate(maximumBuffers: 1), p = UnsafeMutablePointer<Float>.allocate(capacity: 512 * n); var i = 0
        while i + 512 <= x[0].count { for k in 0..<n { for j in 0..<512 { p[j * n + k] = x[k][i + j] } }; l[0] = AudioBuffer(mNumberChannels: UInt32(n), mDataByteSize: UInt32(512 * n * 4), mData: p); lies(l.unsafePointer, MTC.host(1000 + Double(i) / r)); i += 512 } }
    func testStand() -> (kanal: Int, tc: TC, fps: Double, wann: Double) { (gefunden, tc, fps, MTC.sek(wann) - 1000) }

    func stand() -> [String: Any] {
        let jetzt = MTC.sek(mach_absolute_time())
        if jetzt - letztePruefung > 1.5, !uid.isEmpty, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { letztePruefung = jetzt
            var lebt: UInt32 = 1; if proc != nil { lebt = Ausgabe.zahl(geraet, kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal); if lebt == 0 || Self.nennrate(geraet) != rate { schliesse(merken: true) } }; if proc == nil { oeffne() } }
        os_unfair_lock_lock(sperre); let (g, w, t, r, p, b, na) = (gefunden, wann, tc, fps, pegel, puffer, nach); os_unfair_lock_unlock(sperre)
        // Das Synchronwort steht am Ende des Frames: beim Lesen beginnt schon das nächste
        let alter = jetzt - MTC.sek(w), da = g >= 0 && alter < 0.25, ro = Nachlauf.lage(alter, g >= 0 ? na : 0, da: da)
        let x = 1 + max(0, da || ro.rollt ? min(alter, max(na, 0.1)) : na) * r
        return ["uid": uid, "fehler": fehler, "sek": g < 0 ? 0 : t.sekunden(x), "kanaele": kanaele, "kanal": g + 1, "da": da, "gesehen": g >= 0, "rollt": ro.rollt, "rest": ro.rest, "tc": g < 0 ? "" : t.plus(Int(x)).text, "fps": g < 0 ? "" : rateName(r, df: t.df), "pegel": b > 0 && p > 0.004 ? 20 * log10(Double(p)) : -120] }
}

// MARK: - MTC lesen
final class MTCEin {
    private final class Quelle { let name: String; var teile = [UInt8](repeating: 0, count: 8), folge = 0, tc = TC(), fps = 0.0, wann = 0.0, gesehen = false, qf = 0.0, abstand = 0.0, anz = 0, sysex: [UInt8] = [], steht = true, nach = 0.0, gut = 0.0; init(_ n: String) { name = n } }
    private var client = MIDIClientRef(), port = MIDIPortRef(), ziel = MIDIEndpointRef(), quellen: [MIDIEndpointRef: Quelle] = [:], eigen: Quelle, weg: [Quelle] = [] // weg: abgezogene Anschlüsse, deren Uhr noch zu sehen ist
    private let sperre = NSLock(); private let auslassen: () -> [MIDIEndpointRef]
    static let zielName = "TC Marker MTC Eingang"
    init(auslassen a: @escaping () -> [MIDIEndpointRef]) {
        auslassen = a; eigen = Quelle(Self.zielName)
        MIDIClientCreateWithBlock("TC Marker Eingang" as CFString, &client) { [weak self] m in if m.pointee.messageID == .msgSetupChanged { self?.verbinde() } }
        MIDIInputPortCreateWithBlock(client, "Eingang" as CFString, &port) { [weak self] l, ref in guard let self, let ref else { return }; let e = MIDIEndpointRef(UInt(bitPattern: ref)); self.sperre.lock(); defer { self.sperre.unlock() }; if let q = self.quellen[e] { self.lies(l, q) } }
        MIDIDestinationCreateWithBlock(client, Self.zielName as CFString, &ziel) { [weak self] l, _ in guard let self else { return }; self.sperre.lock(); self.lies(l, self.eigen); self.sperre.unlock() }
        verbinde()
    }
    private func verbinde() { let nicht = auslassen(), alle = (0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.filter { !nicht.contains($0) }; sperre.lock(); let alt = quellen
        quellen = [:]; weg += alt.filter { !alle.contains($0.key) && $0.value.gesehen }.map { $0.value }; for e in alle { if let q = alt[e] { quellen[e] = q; continue }; var n: Unmanaged<CFString>?; MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &n); let name = (n?.takeRetainedValue() as String?) ?? "MIDI"; if let i = weg.firstIndex(where: { $0.name == name }) { quellen[e] = weg.remove(at: i) } else { quellen[e] = Quelle(name) } }; sperre.unlock()
        for e in alle where alt[e] == nil { MIDIPortConnectSource(port, e, UnsafeMutableRawPointer(bitPattern: UInt(e))) } }
    private func lies(_ l: UnsafePointer<MIDIPacketList>, _ q: Quelle) {
        for p in l.unsafeSequence() { let t = p.pointee.timeStamp == 0 ? mach_absolute_time() : p.pointee.timeStamp, n = Int(p.pointee.length)
            let d = UnsafeRawPointer(p).advanced(by: MemoryLayout<MIDIPacket>.offset(of: \.data)!).assumingMemoryBound(to: UInt8.self); var i = 0
            while i < n { let b = d[i]
                if b == 0xF1, i + 1 < n { viertel(d[i + 1], MTC.sek(t), q); i += 2; continue }
                if b >= 0xF8 { i += 1; continue }
                if b == 0xF0 { q.sysex = [b] } else if !q.sysex.isEmpty { if q.sysex.count < 12 { q.sysex.append(b) }; if b == 0xF7 { ganz(q.sysex, MTC.sek(t), q); q.sysex = [] } else if b >= 0x80 { q.sysex = [] } }
                i += 1 } } }
    private static func art(_ k: Int) -> (Int, Bool) { k == 0 ? (24, false) : k == 1 ? (25, false) : (30, k == 2) }
    private func ganz(_ b: [UInt8], _ t: Double, _ q: Quelle) { guard b.count == 10, b[1] == 0x7F, b[3] == 1, b[4] == 1 else { return }; let (f, df) = Self.art(Int(b[5] >> 5) & 3); let x = TC(h: Int(b[5] & 31), m: Int(b[6]), s: Int(b[7]), f: Int(b[8]), fps: f, df: df); guard x.gueltig else { return }; q.tc = x; q.wann = t; q.gesehen = true; q.steht = true; q.folge = 0; if q.fps == 0 { q.fps = df ? 29.97 : Double(f) } }
    private func viertel(_ b: UInt8, _ t: Double, _ q: Quelle) {
        let k = Int(b >> 4) & 7, d = t - q.qf; q.qf = t; if d > 0.002 && d < 0.03 { if q.anz < 240 { q.anz += 1 }; q.abstand += (d - q.abstand) / Double(q.anz) } else if d >= 0.03 { q.anz = 0; q.abstand = 0 }
        q.folge = k == 0 ? 1 : (q.folge == k ? k + 1 : 0); q.teile[k] = b & 15
        // Erst ein ganzer Satz gilt als Signal, danach jedes Stück, das dazu passt. Sonst zeigt ein einzelnes Viertel nach einer Pause kurz eine falsche Zeit
        if q.folge > 0 && t - q.gut < 0.1 { q.gut = t; q.nach = Nachlauf.sek }
        if q.folge == 8 { let v = q.teile.map(Int.init), (f, df) = Self.art(v[7] >> 1 & 3), x = TC(h: v[6] | (v[7] & 1) << 4, m: v[4] | v[5] << 4, s: v[2] | v[3] << 4, f: v[0] | v[1] << 4, fps: f, df: df); q.folge = 0; guard x.gueltig else { return }
            // Die acht Teile dauern zwei Frames. Beim letzten sind 1,75 Frames vergangen.
            q.tc = x.plus(1); q.wann = t - 0.75 / Double(f); q.gut = t; q.nach = Nachlauf.sek; q.gesehen = true; q.steht = false; if q.abstand > 0 { q.fps = 0.25 / q.abstand } } }
    func stand() -> [String: Any] { let jetzt = MTC.sek(mach_absolute_time()); sperre.lock(); defer { sperre.unlock() }; let alle = [eigen] + (quellen.values + weg).sorted { $0.name < $1.name }, da = [eigen] + quellen.values.sorted { $0.name < $1.name }
        return ["quellen": alle.filter { $0.gesehen }.map { q -> [String: Any] in let da = !q.steht && jetzt - q.gut < 0.25, r = q.fps > 0 ? q.fps : Double(q.tc.fps), ro = Nachlauf.lage(jetzt - q.gut, q.steht ? 0 : q.nach, da: da), z = da || ro.rollt ? min(jetzt, q.gut + max(q.nach, 0.05)) - q.wann : !q.steht && q.nach > 0 ? q.gut + q.nach - q.wann : 0; return ["name": q.name, "da": da, "rollt": ro.rollt, "rest": ro.rest, "tc": q.tc.plus(max(0, Int(z * r))).text, "sek": q.tc.sekunden(max(0, z * r)), "fps": rateName(q.tc.df ? 29.97 : q.anz > 100 ? r : Double(q.tc.fps), df: q.tc.df)] }, "ports": da.map { $0.name }] }
}
