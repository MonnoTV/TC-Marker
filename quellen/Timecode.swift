import Foundation
import CoreMIDI

/// LTC-Signal (SMPTE 12M, Biphase Mark). Jedes Frame hat gerade viele Einsen und startet darum immer mit gleichem Pegel:
/// Der Wert zu jedem Zeitpunkt lässt sich direkt ausrechnen, ohne Zustand.
struct LTC {
    static func bits(frame f: Int, fps: Int) -> [Bool] {
        let tag = 24 * 3600 * fps, n = ((f % tag) + tag) % tag
        let ff = n % fps, s = n / fps % 60, m = n / fps / 60 % 60, h = n / fps / 3600
        var b = [Bool](repeating: false, count: 80)
        func setze(_ v: Int, _ ab: Int, _ laenge: Int) { for i in 0..<laenge { b[ab + i] = (v >> i) & 1 == 1 } }
        setze(ff % 10, 0, 4); setze(ff / 10, 8, 2); setze(s % 10, 16, 4); setze(s / 10, 24, 3)
        setze(m % 10, 32, 4); setze(m / 10, 40, 3); setze(h % 10, 48, 4); setze(h / 10, 56, 2)
        for i in 66...77 { b[i] = true }; b[79] = true // Sync 0011 1111 1111 1101
        if b.filter({ $0 }).count % 2 == 1 { b[fps == 25 ? 59 : 27] = true }
        return b
    }
    /// 160 halbe Bits als +1/-1
    static func pegel(frame: Int, fps: Int, in p: UnsafeMutablePointer<Float>) {
        var l: Float = 1; let b = bits(frame: frame, fps: fps)
        for i in 0..<80 { l = -l; p[i * 2] = l; if b[i] { l = -l }; p[i * 2 + 1] = l }
    }
}

final class MTC {
    private var client = MIDIClientRef(), port = MIDIPortRef()
    private(set) var quelle = MIDIEndpointRef()
    private let q = DispatchQueue(label: "mtc", qos: .userInteractive); private var timer: DispatchSourceTimer?
    private var naechstes = 0
    private(set) var laeuft = false
    var an = false, ziele: Set<String> = []
    /// Liefert (Songzeit in s, Hostzeit dazu) oder nil, wenn nichts läuft.
    var uhr: () -> (zeit: Double, host: UInt64)? = { nil }
    var fps = 30, versatz = 0.0
    private static let tb: Double = { var t = mach_timebase_info(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()
    static func sek(_ h: UInt64) -> Double { Double(h) * tb }
    static func host(_ s: Double) -> UInt64 { UInt64(max(0, s) / tb) }

    init() {
        MIDIClientCreateWithBlock("TC Marker" as CFString, &client) { _ in }
        MIDIOutputPortCreate(client, "Timecode" as CFString, &port)
        MIDISourceCreate(client, "TC Marker MTC" as CFString, &quelle)
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: q); t.schedule(deadline: .now(), repeating: .milliseconds(8), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.takt() }; t.resume(); timer = t
    }
    static func liste() -> [[String: String]] {
        (0..<MIDIGetNumberOfDestinations()).compactMap { i in let e = MIDIGetDestination(i); var n: Unmanaged<CFString>?; var id: Int32 = 0
            MIDIObjectGetStringProperty(e, kMIDIPropertyDisplayName, &n); MIDIObjectGetIntegerProperty(e, kMIDIPropertyUniqueID, &id)
            let name = (n?.takeRetainedValue() as String?) ?? "MIDI \(i + 1)"; return name == MTCEin.zielName ? nil : ["id": String(id), "name": name] }
    }
    private func sende(_ bytes: [UInt8], _ wann: UInt64) {
        var l = MIDIPacketList(); let p = MIDIPacketListInit(&l); _ = MIDIPacketListAdd(&l, 1024, p, wann, bytes.count, bytes)
        MIDIReceived(quelle, &l)
        for i in 0..<MIDIGetNumberOfDestinations() { let e = MIDIGetDestination(i); var id: Int32 = 0; MIDIObjectGetIntegerProperty(e, kMIDIPropertyUniqueID, &id); if ziele.contains(String(id)) { MIDISend(port, e, &l) } }
    }
    private var kennung: UInt8 { fps == 24 ? 0 : fps == 25 ? 1 : 3 }
    func teile(_ f: Int) -> (h: Int, m: Int, s: Int, f: Int) { let n = ((f % (86400 * fps)) + 86400 * fps) % (86400 * fps); return (n / fps / 3600, n / fps / 60 % 60, n / fps % 60, n % fps) }
    static func viertel(_ k: Int, h: Int, m: Int, s: Int, f: Int, art: UInt8) -> UInt8 {
        let v = [f & 15, f >> 4, s & 15, s >> 4, m & 15, m >> 4, h & 15, (h >> 4) | Int(art) << 1][k]; return UInt8(k << 4 | v & 15) }

    private func takt() {
        guard an, let u = uhr() else { laeuft = false; return }
        let jetzt = Self.sek(mach_absolute_time()), qps = Double(fps * 4)
        // Song-Zeit z liegt bei Hostzeit u.host + (z - u.zeit)
        let hostSek = Self.sek(u.host), basis = u.zeit + versatz + jetzt - hostSek, qJetzt = basis * qps
        if !laeuft || abs(Double(naechstes) - qJetzt) > qps * 0.12 {
            laeuft = true; naechstes = Int((qJetzt / 8).rounded(.up)) * 8
            let t = teile(naechstes / 4); sende([0xF0, 0x7F, 0x7F, 0x01, 0x01, kennung << 5 | UInt8(t.h), UInt8(t.m), UInt8(t.s), UInt8(t.f), 0xF7], mach_absolute_time())
        }
        while Double(naechstes) < qJetzt + qps * 0.025 {
            let k = ((naechstes % 8) + 8) % 8, t = teile((naechstes - k) / 4)
            sende([0xF1, Self.viertel(k, h: t.h, m: t.m, s: t.s, f: t.f, art: kennung)], Self.host(jetzt + (Double(naechstes) - qJetzt) / qps)); naechstes += 1
        }
    }
}
