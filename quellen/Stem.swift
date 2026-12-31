import Foundation
import AVFoundation
import Accelerate

/// Sprache der Oberfläche, «de» oder «en». Die App setzt sie beim Start.
var sprache = "de"
func _t(_ de: String, _ en: String) -> String { sprache == "en" ? en : de }

struct Fehler: LocalizedError { let text: String; init(_ t: String) { text = t }; var errorDescription: String? { text } }

enum Ordner {
    static let basis: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TC Marker")
        let hier = u.appendingPathComponent("aktuell.json"), test = CommandLine.arguments.contains { $0 == "--test" || $0 == "--selbsttest" }; try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        // Bis 1.9 hieß die App Cue Marker: letzten Stand mitnehmen
        if !test, !FileManager.default.fileExists(atPath: hier.path) { try? FileManager.default.copyItem(at: u.deletingLastPathComponent().appendingPathComponent("Cue Marker/aktuell.json"), to: hier) }
        return u
    }()
    static let cache: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("TC Marker")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u
    }()
}

enum Art { case i16, i24, i32, f32 }

/// Eine Tonspur. WAV wird direkt von der Platte gelesen (mmap), alles andere einmal in den Cache gewandelt.
final class Stem {
    let pfad: String
    private(set) var rate = 44100.0
    private(set) var kanaele = 2
    private(set) var art = Art.i16
    private(set) var frames = 0
    private(set) var daten: UnsafeRawPointer!
    private var karte: UnsafeMutableRawPointer?
    private var kartenLaenge = 0
    var schritt = 4
    // Lage auf der Zeitachse vom Song, in Frames: `null` ist die Stelle vom Dateianfang, hörbar ist [an, aus)
    private(set) var null = 0, an = 0, aus = 0, geschnitten = false
    /// Sekunden: `ab` Dateianfang auf der Zeitachse (auch negativ), `von` und `bis` Schnitt in Dateizeit, `bis` < 0 heißt bis zum Ende
    func lege(_ ab: Double, _ von: Double, _ bis: Double) {
        let v = max(0, min(frames, Int((von * rate).rounded()))), b = bis < 0 ? frames : max(v, min(frames, Int((bis * rate).rounded())))
        null = Int((ab * rate).rounded()); an = max(0, null + v); aus = max(an, null + b); geschnitten = v > 0 || b < frames || null < 0 }

    init(pfad: String) throws {
        self.pfad = pfad
        guard FileManager.default.fileExists(atPath: pfad) else { throw Fehler(_t("Datei fehlt: ", "File missing: ") + (pfad as NSString).lastPathComponent) }
        if (try? oeffneWav(pfad)) != true { _ = try oeffneWav(try Stem.wandle(pfad, rate: nil)) }
    }
    deinit { if let k = karte { munmap(k, kartenLaenge) } }

    /// Andere Samplerate als der Song: gewandelte Kopie im Cache.
    func inRate(_ r: Double) throws -> Stem { r == rate ? self : try Stem(cache: Stem.wandle(pfad, rate: r), original: pfad) }
    private init(cache: String, original: String) throws { pfad = original; if try !oeffneWav(cache) { throw Fehler(_t("Cache unlesbar", "Cache unreadable")) } }

    private func oeffneWav(_ p: String) throws -> Bool {
        let fd = open(p, O_RDONLY); guard fd >= 0 else { throw Fehler(_t("Kann \((p as NSString).lastPathComponent) nicht öffnen", "Cannot open \((p as NSString).lastPathComponent)")) }
        defer { close(fd) }
        var st = stat(); fstat(fd, &st); let n = Int(st.st_size); guard n > 44 else { return false }
        guard let k = mmap(nil, n, PROT_READ, MAP_PRIVATE, fd, 0), k != MAP_FAILED else { throw Fehler(_t("mmap fehlgeschlagen", "mmap failed")) }
        let b = UnsafeRawPointer(k)
        func u32(_ o: Int) -> Int { Int(b.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
        func u16(_ o: Int) -> Int { Int(b.loadUnaligned(fromByteOffset: o, as: UInt16.self)) }
        var ok = false
        if u32(0) == 0x46464952 || u32(0) == 0x34364652, u32(8) == 0x45564157 { // RIFF/RF64 + WAVE
            var o = 12, fmt = false
            while o + 8 <= n {
                let id = u32(o); var len = u32(o + 4); let start = o + 8
                if id == 0x20746d66, start + 16 <= n { // fmt
                    var tag = u16(start); kanaele = u16(start + 2); rate = Double(u32(start + 4)); let bits = u16(start + 14)
                    if tag == 0xFFFE, len >= 26 { tag = u16(start + 24) }
                    switch (tag, bits) { case (1, 16): art = .i16; case (1, 24): art = .i24; case (1, 32): art = .i32; case (3, 32): art = .f32; default: munmap(k, n); return false }
                    schritt = kanaele * bits / 8; fmt = kanaele > 0 && rate >= 4000 && rate <= 768000
                } else if id == 0x61746164, fmt { // data
                    if len == 0xFFFFFFFF || start + len > n { len = n - start }
                    daten = b + start; frames = len / schritt; ok = frames > 0; break
                }
                o = start + len + (len & 1)
            }
        }
        if !ok { munmap(k, n); return false }
        karte = k; kartenLaenge = n; null = 0; an = 0; aus = frames; geschnitten = false; return true
    }

    private static func wandle(_ pfad: String, rate: Double?) throws -> String {
        let at = try FileManager.default.attributesOfItem(atPath: pfad)
        let schluessel = "\(pfad)|\(at[.size] ?? 0)|\((at[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(rate ?? 0)"
        var h: UInt64 = 14695981039346656037; for c in schluessel.utf8 { h = (h ^ UInt64(c)) &* 1099511628211 }
        let ziel = Ordner.cache.appendingPathComponent(String(h, radix: 16) + ".wav")
        if FileManager.default.fileExists(atPath: ziel.path) { return ziel.path }
        let ein: AVAudioFile
        do { ein = try AVAudioFile(forReading: URL(fileURLWithPath: pfad)) } catch { throw Fehler(_t("\((pfad as NSString).lastPathComponent) hat keinen lesbaren Ton", "\((pfad as NSString).lastPathComponent) has no readable audio")) }
        let r = rate ?? ein.fileFormat.sampleRate, ch = min(2, ein.processingFormat.channelCount)
        let tmp = ziel.deletingPathExtension().appendingPathExtension("teil.wav"); try? FileManager.default.removeItem(at: tmp)
        let aus: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: r, AVNumberOfChannelsKey: ch, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
        try autoreleasepool {
            let datei = try AVAudioFile(forWriting: tmp, settings: aus, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let conv = AVAudioConverter(from: ein.processingFormat, to: datei.processingFormat),
                  let raus = AVAudioPCMBuffer(pcmFormat: datei.processingFormat, frameCapacity: 65536),
                  let rein = AVAudioPCMBuffer(pcmFormat: ein.processingFormat, frameCapacity: 65536) else { throw Fehler(_t("Format nicht unterstützt", "Format not supported")) }
            var ende = false, leseFehler: Error?
            while true {
                var e: NSError?
                let s = conv.convert(to: raus, error: &e) { _, status in
                    if ende || ein.framePosition >= ein.length { ende = true; status.pointee = .endOfStream; return nil }
                    do { try ein.read(into: rein) } catch { leseFehler = error; ende = true; status.pointee = .endOfStream; return nil }
                    if rein.frameLength == 0 { ende = true; status.pointee = .endOfStream; return nil }
                    status.pointee = .haveData; return rein
                }
                if let e { throw e }; if let leseFehler { throw leseFehler }
                if raus.frameLength > 0 { try datei.write(from: raus) }
                if s != .haveData { break }
            }
        }
        try FileManager.default.moveItem(at: tmp, to: ziel); return ziel.path
    }

    @inline(__always) func wert(_ frame: Int, _ k: Int) -> Float {
        let p = daten + frame * schritt
        switch art {
        case .i16: return Float(p.loadUnaligned(fromByteOffset: k * 2, as: Int16.self)) * (1 / 32768)
        case .i24:
            let q = p + k * 3; let v = Int32(q.load(as: UInt8.self)) << 8 | Int32(q.load(fromByteOffset: 1, as: UInt8.self)) << 16 | Int32(q.load(fromByteOffset: 2, as: Int8.self)) << 24
            return Float(v) * (1 / 2147483648)
        case .i32: return Float(p.loadUnaligned(fromByteOffset: k * 4, as: Int32.self)) * (1 / 2147483648)
        case .f32: return p.loadUnaligned(fromByteOffset: k * 4, as: Float.self)
        }
    }

    /// Mischt in Echtzeit in zwei Puffer, mit Rampe von g0 nach g1.
    func mische(ab: Int, anzahl: Int, l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>, g0: Float, g1: Float) {
        if g0 == 0 && g1 == 0 { return }
        let a = max(0, an - ab), e = min(anzahl, aus - ab); if a >= e { return }
        let dg = (g1 - g0) / Float(anzahl), k2 = kanaele > 1 ? 1 : 0, o = ab - null
        // Am Schnitt 3 ms weich, sonst knackt es
        if geschnitten && (ab + a < an + 128 || ab + e > aus - 128) {
            for i in a..<e { let w = Float(min(128, ab + i - an, aus - 1 - ab - i)) / 128, g = (g0 + dg * Float(i)) * w; l[i] += wert(o + i, 0) * g; r[i] += wert(o + i, k2) * g }; return }
        for i in a..<e { let g = g0 + dg * Float(i); l[i] += wert(o + i, 0) * g; r[i] += wert(o + i, k2) * g }
    }

    /// Mono in Songzeit ab max(0, von). Vor dem Track ist Stille, nach seinem Ende hört das Feld auf.
    func mono(von: Int, bis: Int) -> [Float] {
        let s = max(0, von), (o, a0, e0) = (null, an, aus), e = min(e0, bis), a = max(s, a0); if e <= a { return [] }
        var x = [Float](repeating: 0, count: e - s); let k2 = kanaele > 1 ? 1 : 0
        x.withUnsafeMutableBufferPointer { b in for i in a..<e { b[i - s] = (wert(i - o, 0) + wert(i - o, k2)) * 0.5 } }
        return x
    }
    /// Mono in Dateizeit, ohne Lage und Schnitt
    func roh() -> [Float] {
        var x = [Float](repeating: 0, count: frames); let k2 = kanaele > 1 ? 1 : 0
        x.withUnsafeMutableBufferPointer { b in for i in 0..<frames { b[i] = (wert(i, 0) + wert(i, k2)) * 0.5 } }
        return x
    }

    /// Spitzenwerte, 200 pro Sekunde, als Bytes.
    func spitzen(proSek: Double = 200) -> [UInt8] {
        let n = Int(Double(frames) / rate * proSek) + 1; var aus = [UInt8](repeating: 0, count: n); let k2 = kanaele > 1 ? 1 : 0
        for i in 0..<n {
            let a = Int(Double(i) / proSek * rate), e = min(frames, Int(Double(i + 1) / proSek * rate)); var m: Float = 0
            var j = a; while j < e { m = max(m, max(abs(wert(j, 0)), abs(wert(j, k2)))); j += 2 }
            aus[i] = UInt8(min(255, m * 255))
        }
        return aus
    }

    /// Seiten vorladen, damit der Audio-Thread nie auf die Platte wartet.
    func vorladen(ab: Int, anzahl: Int) {
        let a = max(0, ab - null) * schritt, e = min(frames, ab - null + anzahl) * schritt; if e <= a { return }
        let seite = 16384; var s: UInt8 = 0, o = a
        while o < e { s &+= daten.load(fromByteOffset: o, as: UInt8.self); o += seite }
        s &+= daten.load(fromByteOffset: e - 1, as: UInt8.self); if s == 1 { kartenLaenge += 0 }
    }
}
