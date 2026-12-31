import Foundation
import CoreAudio

/// Prüft LTC und MTC durch Zurücklesen.
func selbsttest() {
    var fehler = 0
    func ltcLies(_ x: [Float], fps: Int) -> [Int] { // Nulldurchgänge -> Bits -> Frames
        let rate = 48000.0, bit = rate / Double(fps) / 80; var kanten: [Int] = []
        for i in 1..<x.count where (x[i] > 0) != (x[i - 1] > 0) { kanten.append(i) }
        var bits: [Bool] = [], i = 0; while i + 1 < kanten.count { let d = Double(kanten[i + 1] - kanten[i]); if d < bit * 0.75 { bits.append(true); i += 2 } else { bits.append(false); i += 1 } }
        let sync = "0011111111111101".map { $0 == "1" }; var aus: [Int] = []; var k = 64
        while k + 16 <= bits.count { if Array(bits[k..<k + 16]) == sync { let b = Array(bits[(k - 64)..<k]); func w(_ a: Int, _ n: Int) -> Int { (0..<n).reduce(0) { $0 + (b[a + $1] ? 1 << $1 : 0) } }
            let f = w(0, 4) + 10 * w(8, 2), s = w(16, 4) + 10 * w(24, 3), m = w(32, 4) + 10 * w(40, 3), h = w(48, 4) + 10 * w(56, 2); aus.append(((h * 60 + m) * 60 + s) * fps + f); k += 80 } else { k += 1 } }
        return aus }
    let a = Ausgabe()
    for fps in [24, 25, 30] { for start in [3600.0, 86390, 45296.4] { a.fps = fps; let n = 48000 * 3; var x = [Float](repeating: 0, count: n), letzter = Int.min, p: [Float] = []
        for i in 0..<n { let hb = (Double(i) / 48000 + start) * Double(fps) * 160, fr = Int((hb / 160).rounded(.down)); if fr != letzter { letzter = fr; p = a.testPuffer(fr) }; x[i] = p[max(0, min(159, Int(hb - Double(fr) * 160)))] }
        let l = ltcLies(x, fps: fps), erwartet = Int((start * Double(fps)).rounded(.up)); let folge = zip(l.dropFirst(), l).allSatisfy { $0 - $1 == 1 }; let ok = l.count >= fps * 3 - 2 && folge && abs(l[0] - erwartet) <= 1
        if !ok { fehler += 1 }; print("LTC \(fps) fps ab \(start): \(l.count) Frames, erstes \(l.first ?? -1) (erwartet \(erwartet)) \(ok ? "ok" : "FEHLER")") } }
    for (fps, art) in [(24, UInt8(0)), (25, 1), (30, 3)] { let v = (0..<8).map { MTC.viertel($0, h: 17, m: 45, s: 38, f: 23, art: art) }
        let n = v.map { Int($0 & 15) }; let ok = n[0] + n[1] * 16 == 23 && n[2] + n[3] * 16 == 38 && n[4] + n[5] * 16 == 45 && n[6] + (n[7] & 1) * 16 == 17 && n[7] >> 1 == Int(art) && zip(v, 0..<8).allSatisfy { Int($0 >> 4) == $1 }
        if !ok { fehler += 1 }; print("MTC \(fps) fps \(ok ? "ok" : "FEHLER")") }
    // Ganzer Weg: Stem aus Datei, LTC auf Kanal 3 von 4 und auf Kanal 2 von 2
    let rate = 48000, frames = rate * 3, pfad = NSTemporaryDirectory() + "cm-test.wav"; var kopf = Data("RIFF".utf8)
    func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { kopf.append(contentsOf: $0) } }; func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { kopf.append(contentsOf: $0) } }
    u32(36 + frames * 4); kopf.append(Data("WAVEfmt ".utf8)); u32(16); u16(1); u16(2); u32(rate); u32(rate * 4); u16(4); u16(16); kopf.append(Data("data".utf8)); u32(frames * 4)
    for i in 0..<frames { u16(Int(UInt16(bitPattern: Int16(sin(Double(i) * 0.05) * 8000)))); u16(0) }; try! kopf.write(to: URL(fileURLWithPath: pfad))
    let stem = try! Stem(pfad: pfad)
    for (k, lk) in [(4, 2), (2, 1)] { let g = Ausgabe(); g.setze(stems: [stem], gains: [1], rate: 48000, stumm: true); g.fps = 25; g.versatz = 3600; g.ltcAn = true; g.ltcKanal = lk; g.ltcPegel = 0.5; g.startOhneGeraet(0)
        var aus = [[Float]](repeating: [], count: k); let abl = AudioBufferList.allocate(maximumBuffers: k); for i in 0..<k { abl[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 512 * 4, mData: UnsafeMutableRawPointer.allocate(byteCount: 512 * 4, alignment: 16)) }
        for _ in 0..<(frames / 512) { g.rendere(512, 1, abl.unsafeMutablePointer); for i in 0..<k { let q = abl[i].mData!.assumingMemoryBound(to: Float.self); aus[i] += (0..<512).map { q[$0] } } }
        let l = ltcLies(aus[lk], fps: 25), folge = zip(l.dropFirst(), l).allSatisfy { $0 - $1 == 1 }, m = aus[0].map(abs).max()!, erwartet: Float = k == 2 ? 0.122 : 0.244
        let ok = l.count >= 72 && folge && l[0] == 90001 && abs(m - erwartet) < 0.01 && (k == 2 || aus[3].allSatisfy { $0 == 0 }); if !ok { fehler += 1 }
        print("Ausgabe \(k) Kanäle, LTC auf \(lk + 1): \(l.count) Frames, Musik \(m) \(ok ? "ok" : "FEHLER")") }
    // Tracks: verschoben, geschnitten, vor den Songanfang gezogen. Jedes Sample muss an seiner Stelle liegen
    for (ab, von, bis) in [(0.0, 0.0, -1.0), (1, 0, -1), (1, 0.5, 2), (-0.5, 0, -1), (-0.5, 1, 1.75), (0.25, 0, 1)] { let s = try! Stem(pfad: pfad), g = Ausgabe(); g.setze(stems: [s], gains: [1], rate: 48000, stumm: true); g.lege([s], [[ab, von, bis]]); g.startOhneGeraet(0)
        let abl = AudioBufferList.allocate(maximumBuffers: 2); for i in 0..<2 { abl[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 512 * 4, mData: UnsafeMutableRawPointer.allocate(byteCount: 512 * 4, alignment: 16)) }
        var x: [Float] = []; for _ in 0..<420 { g.rendere(512, 1, abl.unsafeMutablePointer); let q = abl[0].mData!.assumingMemoryBound(to: Float.self); x += (0..<512).map { q[$0] } }
        let e = bis < 0 ? 3 : bis, a0 = Int(max(0, ab + von) * 48000), a1 = Int((ab + e) * 48000), m = s.mono(von: 0, bis: 1 << 40); var ok = g.laenge == a1 && m.count == a1
        for i in 512..<x.count { let f = i - Int(ab * 48000), soll: Float = i >= a0 && i < a1 ? Float(Int16(sin(Double(f) * 0.05) * 8000)) / 32768 : 0; let rand = i >= a0 && i < a0 + 128 || i < a1 && i >= a1 - 130
            if rand ? abs(x[i]) > abs(soll) + 1e-5 : abs(x[i] - soll) > 1e-4 { ok = false; break }; if i < m.count, abs(m[i] - soll / 2) > 1e-4 { ok = false; break } }
        if !ok { fehler += 1 }; print("Track ab \(ab), Schnitt \(von) bis \(bis): \(ok ? "ok" : "FEHLER")") }
    // Vorgemerkter Sprung: mitten im Puffer, genau auf der Puffergrenze und zu spät bestellt. Danach zählt jedes Sample ab der neuen Stelle
    for (bei, nach, von) in [(1.0, 2.0, 0.5), (0.512, 0.1, 0.0), (0.4, 1.5, 0.5)] { let s = try! Stem(pfad: pfad), g = Ausgabe(); g.setze(stems: [s], gains: [1], rate: 48000, stumm: true); g.startOhneGeraet(Int(von * 48000)); g.fps = 25; g.versatz = 0; g.ltcAn = true; g.ltcKanal = 2; g.springe(bei, nach, von: von)
        let abl = AudioBufferList.allocate(maximumBuffers: 3); for i in 0..<3 { abl[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 512 * 4, mData: UnsafeMutableRawPointer.allocate(byteCount: 512 * 4, alignment: 16)) }
        var x: [Float] = [], lt: [Float] = [], uhrOk = true; let h0 = mach_absolute_time() + MTC.host(0.1), v = Int(von * 48000), b = max(v, Int(bei * 48000)), z = Int(nach * 48000) + max(0, v - Int(bei * 48000))
        for k in 0..<90 { while MTC.sek(mach_absolute_time()) < MTC.sek(h0) - 0.1 + Double(k * 512) / 48000 { usleep(500) }; g.rendere(512, h0 + MTC.host(Double(k * 512) / 48000), abl.unsafeMutablePointer); let q = abl[0].mData!.assumingMemoryBound(to: Float.self), w = abl[2].mData!.assumingMemoryBound(to: Float.self); x += (0..<512).map { q[$0] }; lt += (0..<512).map { w[$0] }
            // Die Uhr zeigt im selben Moment, was dann wirklich zu hören ist: vor dem Sprung die alte, danach die neue Stelle
            let jetzt = mach_absolute_time(), u = g.zeit(), ist = u.zeit + MTC.sek(jetzt) - MTC.sek(u.host), n = v + Int((MTC.sek(jetzt) - MTC.sek(h0)) * 48000), soll = Double(n < b ? n : z + n - b) / 48000; if abs(ist - soll) > 0.001 && abs(n - b) > 100 && n > v { uhrOk = false } }
        var ok = true; for i in 512..<x.count { let n = v + i, f = n < b ? n : z + n - b; if n >= b && n < b + 240 { continue }; let soll = Float(Int16(sin(Double(f) * 0.05) * 8000)) / 32768; if abs(x[i] - soll) > 1e-4 { ok = false; break } }
        let l = ltcLies(lt, fps: 25), neu = l.filter { $0 >= Int(nach * 25) }.count; if l.isEmpty || (nach > bei && neu < 4) { ok = false }
        if !ok || !uhrOk { fehler += 1 }; print("Sprung bei \(bei) nach \(nach), ab \(von): Ton \(ok ? "ok" : "FEHLER"), Uhr \(uhrOk ? "ok" : "FEHLER")") }
    // Kurz vor der Eins umbestellt: Der Ton ist bei 0.5 schon nach 2.0 gesprungen, zu hören ist noch die alte Stelle. Danach gilt das neue Ziel im Takt, die alte Stelle oder erst der spätere Sprung
    for (n, bei, nach) in [("anderes Ziel", 0.5, 1.0), ("abgebrochen", nil, 0.0), ("später", 0.9, 1.5)] as [(String, Double?, Double)] { let s = try! Stem(pfad: pfad), g = Ausgabe(); g.setze(stems: [s], gains: [1], rate: 48000, stumm: true); g.startOhneGeraet(0); g.springe(0.5, 2.0, von: 0)
        let abl = AudioBufferList.allocate(maximumBuffers: 2); for i in 0..<2 { abl[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 512 * 4, mData: UnsafeMutableRawPointer.allocate(byteCount: 512 * 4, alignment: 16)) }
        var x: [Float] = []; let h0 = mach_absolute_time() + MTC.host(0.05), um = 48; var ok = true, uhr = true
        for k in 0..<120 { while MTC.sek(mach_absolute_time()) < MTC.sek(h0) - 0.05 + Double(k * 512) / 48000 { usleep(300) }; if k == um { g.springe(bei, nach, von: MTC.sek(mach_absolute_time()) - MTC.sek(h0)) }
            g.rendere(512, h0 + MTC.host(Double(k * 512) / 48000), abl.unsafeMutablePointer); let q = abl[0].mData!.assumingMemoryBound(to: Float.self); x += (0..<512).map { q[$0] }
            if k == 110 { let u = g.zeit(), t = MTC.sek(mach_absolute_time()), ist = u.zeit + t - MTC.sek(u.host), w = t - MTC.sek(h0), b = bei ?? 9; if abs(ist - (w < b ? w : nach + w - b)) > 0.002 { uhr = false } } }
        for i in (um * 512 + 240)..<x.count { let b = Int((bei ?? 9) * 48000), f = i < b ? i : Int(nach * 48000) + i - b; if i >= b && i < b + 240 { continue }; if abs(x[i] - Float(Int16(sin(Double(f) * 0.05) * 8000)) / 32768) > 1e-4 { ok = false; break } }
        if !ok || !uhr { fehler += 1 }; print("Sprung umbestellt, \(n): Ton \(ok ? "ok" : "FEHLER"), Uhr \(uhr ? "ok" : "FEHLER")") }
    // LTC-Eingang: Raten, Pegel, Rauschen, verpolt, verschliffene Flanken, Kanal 3 von 4 neben Musik
    for (rate, fps, echt, df) in [(48000.0, 24, 23.976, false), (48000, 24, 24, false), (44100, 25, 25, false), (96000, 30, 29.97, false), (48000, 30, 29.97, true), (44100, 30, 30, false)] { for (peg, rausch, pol) in [(Float(0.5), Float(0.02), Float(1)), (0.02, 0.001, -1), (0.9, 0.12, 1)] {
        let start = TC(h: 9, m: 59, s: 57, f: 3, fps: fps, df: df), n = Int(rate * 5); var x = [Float](repeating: 0, count: n), l = Float(0), p: [Float] = [], akt = -1
        for i in 0..<n { let hb = Double(i) / rate * echt * 160, fr = Int(hb / 160); if fr != akt { akt = fr; let t = start.plus(fr); let sek = (t.h * 60 + t.m) * 60 + t.s; var b = LTC.bits(frame: sek * fps + t.f, fps: fps); if df { b[10] = true; b[27].toggle() }; var w: Float = 1; p = []; for q in b { w = -w; p.append(w); if q { w = -w }; p.append(w) } }
            l += (p[max(0, min(159, Int(hb - Double(fr) * 160)))] * peg * pol - l) * 0.5; x[i] = l + Float.random(in: -1...1) * rausch }
        let musik: [Float] = (0..<n).map { i -> Float in let u = Double(i); let a = sin(u * 0.031) * 0.7, b = sin(u * 0.4) * 0.2; return Float(a + b) }; let e = LTCEin(); e.test([musik, musik.map { -$0 }, x, [Float](repeating: 0, count: n)], rate: rate)
        let r = e.testStand(), soll = start.plus(Int((r.wann * echt).rounded()) - 1), ok = r.kanal == 2 && r.tc.gleich(soll) && r.wann > 4.9 && rateName(r.fps, df: r.tc.df) == rateName(echt, df: df)
        if !ok { fehler += 1 }; print("LTC-Eingang \(Int(rate)) Hz, \(echt) fps\(df ? " df" : ""), Pegel \(peg): Kanal \(r.kanal + 1), \(r.tc.text), \(rateName(r.fps, df: r.tc.df)) \(ok ? "ok" : "FEHLER, soll \(soll.text)")") } }
    // Volle User Bits und Störungen: darf nie abstürzen, User Bits dürfen das Lesen nicht stören
    do { var le = LTCLeser(rate: 48000), n = 0, richtig = 0; let start = TC(h: 1, m: 2, s: 3, f: 0, fps: 25, df: false); for f in 0..<100 { let t = start.plus(f); var b = LTC.bits(frame: ((t.h * 60 + t.m) * 60 + t.s) * 25 + t.f, fps: 25); for g in 0..<8 { for q in 4..<8 { b[g * 8 + q] = true } }
            var w: Float = 1, p: [Float] = []; for q in b { w = -w; p.append(w); if q { w = -w }; p.append(w) }; for i in 0..<1920 { if le.nimm(p[i / 12]) { n += 1; if le.tc.gleich(start.plus(f - 1)) { richtig += 1 } } } }
        for _ in 0..<2_000_000 { _ = le.nimm(Float.random(in: -1...1)) }; let puls = (0..<400_000).map { _ in Float.random(in: 0...1) < 0.06 }; var h: Float = 1; for x in puls { if x { h = -h }; _ = le.nimm(h) }
        let ok = n > 95 && richtig == n; if !ok { fehler += 1 }; print("LTC mit vollen User Bits: \(richtig) von \(n) Frames richtig, Störungen überstanden \(ok ? "ok" : "FEHLER")") }
    // LTC rein auf LTC raus: 8 s erzeugen, bei 3 s Pause, bei 5 s Sprung auf eine andere Zeit. Was rauskommt, muss auf den Millisekundenbruchteil zur Quelle passen
    for (soll, fps, df) in [(24.0, 24, false), (25, 25, false), (29.97002997, 30, true), (30, 30, false), (23.976, 24, false)] { let sr = 48000.0, sg = 44100.0, quelle = Ausgabe(), g = Ausgabe(); var lies = LTCLeser(rate: sr), q: Weitergabe.Quelle?, aus = LTCLeser(rate: sg), n = 0, falsch = 0, mx = 0.0, stumm = true, j = 0
        let start = TC(h: 0, m: 9, s: 58, f: 0, fps: fps, df: df), wo = { (t: Double) -> TC in start.plus((t < 5 ? 0 : 4000) + Int((t * soll).rounded(.down))) }
        for i in 0..<Int(8 * sr) { let t = Double(i) / sr, ph = t * soll, x: Float = t > 3 && t < 5 ? 0 : quelle.ltcWert(wo(t), ph - ph.rounded(.down)); if lies.nimm(x) { q = .init(tc: lies.tc, wann: t, rate: lies.fps, bis: t + 0.25) }
            while Double(j) / sg <= t { let u = Double(j) / sg, y = g.durchreicheTest(q, u, rate: sg); j += 1; if u > 3.5 && u < 5 && y != 0 { stumm = false }
                if aus.nimm(y) { n += 1; let da = wo(u - 0.5 / soll), e = (u * soll - (u * soll).rounded()) / soll; if u < 3 || u > 5.5 { if !da.gleich(aus.tc) { falsch += 1 }; mx = max(mx, abs(e)) } } } }
        let ok = n > Int(5.4 * soll) && falsch == 0 && mx < 0.0003 && stumm; if !ok { fehler += 1 }; print("LTC durchgereicht \(soll)\(df ? " df" : ""): \(n) Frames, \(falsch) falsch, höchstens \(Int(mx * 1e6)) µs daneben, Pause \(stumm ? "still" : "NICHT STILL") \(ok ? "ok" : "FEHLER")") }
    do { let e = LTCEin(); let k: [Float] = (0..<240000).map { i -> Float in let a = Float(sin(Double(i) * 0.031) * 0.7); return a + Float.random(in: -0.3...0.3) }; e.test([k], rate: 48000); let ok = e.testStand().kanal < 0; if !ok { fehler += 1 }; print("LTC-Eingang nur Musik und Rauschen: \(ok ? "nichts erkannt, ok" : "FEHLER")") }
    do { let a = TC(h: 1, m: 0, s: 59, f: 20, fps: 25).sekunden(7.5), b = TC(h: 1, m: 1, s: 0, f: 2, fps: 30, df: true).sekunden(0) - TC(h: 1, m: 0, s: 59, f: 29, fps: 30, df: true).sekunden(0), c = TC(h: 1, m: 1, s: 0, f: 2, fps: 30, df: true).sekunden(0), ok = abs(a - 3660.1) < 1e-9 && abs(b - 1001 / 30000) < 1e-9 && abs(c - 3660) < 0.1; if !ok { fehler += 1 }; print("Sekunden für Live: \(a), \(b) \(ok ? "ok" : "FEHLER")") }
    let d1 = TC(h: 1, m: 0, s: 59, f: 29, fps: 30, df: true).plus(1).text, d2 = TC(h: 1, m: 9, s: 59, f: 29, fps: 30, df: true).plus(1).text, d3 = TC(h: 23, m: 59, s: 59, f: 29, fps: 30, df: true).plus(1).text; if [d1, d2, d3] != ["01:01:00;02", "01:10:00;00", "00:00:00;00"] { fehler += 1; print("Drop Frame FEHLER", d1, d2, d3) }
    print(fehler == 0 ? "Alles in Ordnung" : "\(fehler) Fehler") }
