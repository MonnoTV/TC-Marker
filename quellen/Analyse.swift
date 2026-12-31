import Foundation
import Accelerate

struct Treffer { var t: Double; var s: Double }

enum Schlag: String { case kick, snare, hihat, tom, becken, alle }

/// Findet Anschläge. Arbeitet auf logarithmischen Bandenergien, 5 ms Raster.
enum Analyse {
    static let N = 2048, hopSek = 0.005

    /// Bandenergien je Zeitschritt. Speichert nur die Bänder, nicht das ganze Spektrum.
    static func baender(_ x: [Float], fs: Double, fenster: Int = 1024, _ grenzen: [(Double, Double)]) -> [[Float]] {
        let hop = fs * hopSek, n = max(0, Int(Double(x.count) / hop)), halb = N / 2, lg = vDSP_Length(11), nb = grenzen.count
        let bins = grenzen.map { g -> (Int, Int) in let a = min(halb - 2, max(1, Int((g.0 / fs * Double(N)).rounded()))); return (a, max(a + 1, min(halb - 1, Int((g.1 / fs * Double(N)).rounded())))) }
        var aus = [Float](repeating: 0, count: n * nb)
        let setup = vDSP_create_fftsetup(lg, FFTRadix(kFFTRadix2))!; defer { vDSP_destroy_fftsetup(setup) }
        var w = [Float](repeating: 0, count: fenster); vDSP_hann_window(&w, vDSP_Length(fenster), Int32(vDSP_HANN_NORM))
        let teile = 8
        aus.withUnsafeMutableBufferPointer { ap in
            let ab = ap.baseAddress!
            DispatchQueue.concurrentPerform(iterations: teile) { q in
                var buf = [Float](repeating: 0, count: N), re = [Float](repeating: 0, count: halb), im = [Float](repeating: 0, count: halb), mag = [Float](repeating: 0, count: halb)
                for f in stride(from: q, to: n, by: teile) {
                    let start = Int(Double(f) * hop) - fenster / 2
                    vDSP_vclr(&buf, 1, vDSP_Length(N))
                    for i in 0..<fenster { let j = start + i; if j >= 0 && j < x.count { buf[i] = x[j] * w[i] } }
                    re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in
                        var s = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                        buf.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(halb)) }
                        vDSP_fft_zrip(setup, &s, 1, lg, FFTDirection(FFT_FORWARD)); s.imagp[0] = 0
                        vDSP_zvmags(&s, 1, &mag, 1, vDSP_Length(halb))
                    } }
                    mag.withUnsafeBufferPointer { m in for (k, g) in bins.enumerated() { var v: Float = 0; vDSP_sve(m.baseAddress! + g.0, 1, &v, vDSP_Length(g.1 - g.0)); ab[k * n + f] = v } }
                }
            }
        }
        return (0..<nb).map { Array(aus[($0 * n)..<(($0 + 1) * n)]) }
    }
    static func quantil(_ x: [Float], _ q: Double) -> Float { if x.isEmpty { return 0 }; let s = x.sorted(); return s[min(s.count - 1, Int(Double(s.count) * q))] }

    /// Anstieg in dB gegenüber den 15–45 ms davor, Boden relativ zum lautesten Material.
    static func anstieg(_ e: [Float]) -> (d: [Float], db: [Float]) {
        let spitze = max(quantil(e, 0.995), 1e-12), boden = spitze * 1e-4
        let db = e.map { 10 * log10f(($0 + boden) / spitze) }; var d = [Float](repeating: 0, count: e.count)
        for i in 0..<e.count { var m: Float = -40; for j in 3...9 { m = max(m, i - j >= 0 ? db[i - j] : -40) }; d[i] = max(0, db[i] - m) }
        return (d, db)
    }

    /// Lokale Maxima mit Mindestabstand. Zeit = steilste Stelle davor.
    static func gipfel(_ d: [Float], _ staerke: (Int) -> Float, min schwelle: Float, abstand: Int) -> [(i: Int, s: Float)] {
        var aus: [(i: Int, s: Float)] = []
        for i in 1..<max(1, d.count - 1) where d[i] > schwelle && d[i] >= d[i - 1] && d[i] > d[i + 1] {
            let s = staerke(i); if s <= 0 { continue }
            if let l = aus.last, i - l.i < abstand { if s > l.s { aus[aus.count - 1] = (i, s) } } else { aus.append((i, s)) }
        }
        return aus
    }

    /// Genaue Anschlagszeit im Signal: erster Punkt, an dem die Hüllkurve deutlich steigt.
    static func verfeinere(_ x: [Float], fs: Double, um t: Double) -> Double {
        let a = max(0, Int((t - 0.030) * fs)), e = min(x.count, Int((t + 0.015) * fs)), b = max(1, Int(fs * 0.001)); if e - a < 4 * b { return t }
        var h: [Float] = []; var i = a; while i + b <= e { var v: Float = 0; vDSP_measqv(Array(x[i..<i + b]), 1, &v, vDSP_Length(b)); h.append(v); i += b }
        // größter Sprung der Energie über 3 ms
        var best = 0, bw: Float = -1; let sp = (h.max() ?? 0) * 0.02 + 1e-12
        for k in 0..<max(0, h.count - 3) { let nach = (h[k] + h[k + 1] + h[k + 2]) / 3; var vor: Float = 0; for q in max(0, k - 5)..<k { vor += h[q] }; vor /= Float(max(1, min(5, k))); let r = nach * log2f((nach + sp) / (vor + sp)); if r > bw { bw = r; best = k } }
        return bw <= 0 ? t : Double(a + best * b) / fs
    }

    /// Trefferliste mit Stärke 0…1. Die Empfindlichkeit wird erst in der Oberfläche angewandt.
    static func finde(_ x: [Float], fs: Double, art: Schlag) -> [Treffer] {
        if x.count < Int(fs * 0.1) { return [] }
                let ny = fs / 2 - 100
        let ti = baender(x, fs: fs, fenster: 2048, [(35, 105), (160, 320), (75, 220)]), ho = baender(x, fs: fs, [(2000, 5000), (2500, 8000), (8000, min(16000, ny)), (40, min(16000, ny))])
        let kB = ti[0], bB = ti[1], klick = ho[0], rausch = ho[1], hoch = ho[2], alles = ho[3]
        let k = anstieg(kB), b = anstieg(bB), kl = anstieg(klick), r = anstieg(rausch), h = anstieg(hoch), a = anstieg(alles)
        func fenstermax(_ v: [Float], _ i: Int, _ vor: Int, _ nach: Int) -> Float { var m: Float = -99; for j in max(0, i - vor)...min(v.count - 1, i + nach) { m = max(m, v[j]) }; return m }
        func mittel(_ v: [Float], _ i: Int, _ von: Int, _ bis: Int) -> Float { var m: Float = 0, c: Float = 0; for j in (i + von)...(i + bis) where j >= 0 && j < v.count { m += v[j]; c += 1 }; return c > 0 ? m / c : -40 }
        func norm(_ db: Float, _ tiefst: Float) -> Float { max(0, min(1, 1 + db / -tiefst)) }

        let roh: [(i: Int, s: Float)]
        switch art {
        case .kick:
            roh = gipfel(k.d, { i in
                let p = fenstermax(k.db, i, 1, 8), an = fenstermax(k.d, i, 2, 6)
                let tomig = fenstermax(b.db, i, 1, 8) - p           // Toms und Snare tragen mehr in 160–320 Hz
                let schlag = fenstermax(kl.d, i, 4, 4)              // Beater-Klick
                return norm(p, -24) * min(1, an / 14) * (tomig > 6 ? 0.45 : 1) * (0.7 + 0.3 * min(1, schlag / 12))
            }, min: 4, abstand: 16)
        case .snare:
            roh = gipfel(r.d, { i in
                let p = fenstermax(r.db, i, 1, 5), an = fenstermax(r.d, i, 2, 3)
                var et: Float = 0, er: Float = 0; for j in i...min(kB.count - 1, i + 8) { et += kB[j]; er += rausch[j] + bB[j] * 0.5 }
                let hell = 10 * log10f((er + 1e-12) / (et + 1e-12)) // Kick: weit unter 0 dB
                let koerper = fenstermax(b.d, i, 4, 6), kp = fenstermax(b.db, i, 2, 8)
                let nach = mittel(r.db, i, 5, 14) - p               // Kick-Klick ist nach 25 ms weg, Teppich nicht
                if koerper < 5 || kp < -20 { return 0 }
                return norm(p, -20) * min(1, an / 12) * min(1, koerper / 12) * max(0.15, min(1, 1.35 + nach / 14)) * max(0.1, min(1, (hell + 14) / 10))
            }, min: 4, abstand: 16)
        case .hihat:
            roh = gipfel(h.d, { i in norm(fenstermax(h.db, i, 1, 3), -30) * min(1, fenstermax(h.d, i, 1, 2) / 8) }, min: 2.5, abstand: 12)
        case .tom:
            let t = anstieg(ti[2])
            roh = gipfel(t.d, { i in
                let p = fenstermax(t.db, i, 1, 8), halt = mittel(t.db, i, 20, 34) - p
                let teppich = fenstermax(r.db, i, 2, 6), kick = fenstermax(k.db, i, 1, 8)
                if kick - p > 5 { return 0 }
                return norm(p, -20) * min(1, fenstermax(t.d, i, 2, 6) / 12) * max(0, min(1, 1.6 + halt / 9)) * (teppich > -6 ? 0.5 : 1)
            }, min: 4, abstand: 16)
        case .becken:
            roh = gipfel(h.d, { i in
                let p = fenstermax(h.db, i, 1, 5), lang = mittel(h.db, i, 50, 90) - p, vorher = mittel(h.db, i, -20, -5)
                return norm(p, -14) * max(0, min(1, 1.7 + lang / 7)) * min(1, max(0, p - vorher) / 9)
            }, min: 3, abstand: 50)
        case .alle:
            roh = gipfel(a.d, { i in norm(fenstermax(a.db, i, 1, 5), -30) * min(1, fenstermax(a.d, i, 2, 3) / 10) }, min: 3, abstand: 14)
        }
        let mx = max(quantil(roh.map { $0.s }, 0.9), 0.05)
        return roh.map { Treffer(t: verfeinere(x, fs: fs, um: Double($0.i) * hopSek), s: Double(min(1, $0.s / mx))) }
    }

    // MARK: Beatgrid

    struct Raster { var bpm: Double; var start: Double; var takt: Int; var quelle: String; var abweichung: Double }

    /// Aus dem Click-Track: Gerade durch alle Klicks.
    static func ausClick(_ x: [Float], fs: Double, tipp: Double?) -> Raster? {
        let tr = finde(x, fs: fs, art: .alle).filter { $0.s > 0.25 }; if tr.count < 16 { return nil }
        let t = tr.map { $0.t }; let ab = zip(t.dropFirst(), t).map { $0 - $1 }.sorted(); var p = ab[ab.count / 2]
        if let tipp { for f in [1.0, 2, 3, 4, 1.5, 0.5] where abs(60 / (p * f) - tipp) < tipp * 0.03 { p *= f; break } }
        while 60 / p > 200 { p *= 2 }; while 60 / p < 60 { p /= 2 }
        guard let g = gerade(t, p) else { return nil }
        // Eins finden: Der Akzent klingt anders. Merkmal je Klick (Lautstärke, Tonhöhe) nach Zählzeit mitteln.
        var sum = [[Double]](repeating: [0, 0, 0], count: 4)
        for z in t { let i = Int(((z - g.a) / g.b).rounded()); if abs(z - g.a - Double(i) * g.b) > 0.02 || i < 0 { continue }
            let s = Int(z * fs), e = min(x.count, s + Int(fs * 0.03)); if e - s < 100 { continue }
            var en = 0.0, nd = 0.0; for q in s + 1..<e { en += Double(x[q] * x[q]); if (x[q] < 0) != (x[q - 1] < 0) { nd += 1 } }
            sum[i % 4][0] += log(en + 1e-9); sum[i % 4][1] += nd; sum[i % 4][2] += 1 }
        let m = sum.map { [$0[0] / max(1, $0[2]), $0[1] / max(1, $0[2])] }; var eins = 0, best = 0.0
        for i in 0..<4 { let r = (0..<4).filter { $0 != i }; let d1 = abs(m[i][0] - r.map { m[$0][0] }.reduce(0, +) / 3), d2 = abs(m[i][1] - r.map { m[$0][1] }.reduce(0, +) / 3) / 8; if d1 + d2 > best { best = d1 + d2; eins = i } }
        let start = g.a + Double(best > 0.35 ? eins : 0) * g.b
        return Raster(bpm: 60 / g.b, start: norm(start, g.b * 4), takt: 4, quelle: "Click", abweichung: g.fehler)
    }
    static func norm(_ s: Double, _ p: Double) -> Double { let r = s.truncatingRemainder(dividingBy: p); return r < -0.02 ? r + p : (r > p - 0.02 ? r - p : r) }

    static func gerade(_ t: [Double], _ p0: Double) -> (a: Double, b: Double, fehler: Double)? {
        var a = t[0], b = p0
        // vom Anfang aus wachsend anpassen, damit sich kleine Tempofehler nicht aufschaukeln
        for grenze in [16.0, 48, 128, 400, 1e9] { for _ in 0..<3 {
            var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0, n = 0.0
            for z in t { let k = ((z - a) / b).rounded(); if k > grenze { break }; if abs(z - a - k * b) > b * 0.12 { continue }; sx += k; sy += z; sxx += k * k; sxy += k * z; n += 1 }
            let d = n * sxx - sx * sx; if n < 6 || d == 0 { return nil }; b = (n * sxy - sx * sy) / d; a = (sy - b * sx) / n } }
        let f = t.map { z in abs(z - a - ((z - a) / b).rounded() * b) }.filter { $0 < b * 0.12 }.sorted()
        return f.isEmpty ? nil : (a, b, f[f.count / 2])
    }

    /// Ohne Click: Tempo aus den Anschlägen schätzen, dann Phase und Eins.
    static func ausMusik(_ x: [Float], fs: Double, tipp: Double?) -> Raster? {
        let bb = baender(x, fs: fs, [(40, min(16000, fs / 2 - 100)), (35, 110), (2000, 7000)])
        let a = anstieg(bb[0]).d, k = anstieg(bb[1]).d, sn = anstieg(bb[2]).d
        let o = zip(a, zip(k, sn)).map { min(14, $0) + min(14, $1.0) * 0.7 + min(14, $1.1) * 0.5 }; if o.count < 800 { return nil }
        let mw = o.reduce(0, +) / Float(o.count), z = o.map { $0 - mw }
        func kamm(_ bpm: Double) -> (Double, Double) { // Resonanz am Tempo: |Fourier| bei Beat, Achteln und Halben
            var g = 0.0, ph = 0.0
            for (h, w) in [(1.0, 1.0), (2.0, 0.6), (4.0, 0.3)] { let om = 2 * Double.pi * bpm / 60 * h * hopSek; var re = 0.0, im = 0.0, cr = 1.0, ci = 0.0; let dr = cos(om), di = sin(om)
                for v in z { re += Double(v) * cr; im += Double(v) * ci; let n = cr * dr - ci * di; ci = cr * di + ci * dr; cr = n }
                g += w * (re * re + im * im).squareRoot(); if h == 1 { ph = atan2(im, re) } }
            return (g, ph)
        }
        var best = 0.0, bw = -1.0; let von = tipp.map { $0 * 0.985 } ?? 70, bis = tipp.map { $0 * 1.015 } ?? 180
        var b = von; while b <= bis { let w = kamm(b).0 * (tipp == nil ? exp(-0.5 * pow(log2(b / 122) / 0.6, 2)) : 1); if w > bw { bw = w; best = b }; b += 0.05 }
        for sch in [0.01, 0.002] { let m = best; for i in -8...8 { let c = m + Double(i) * sch, w = kamm(c).0; if w > bw || i == -8 { if i == -8 { bw = -1 }; if w > bw { bw = w; best = c } } } }
        if abs(best - best.rounded()) < 0.04 { best = best.rounded() } // Produktionen laufen fast immer auf ganzen BPM
        let p = 60 / best; var anfang = kamm(best).1 / (2 * .pi) * p; if anfang < 0 { anfang += p }
        // Phase an kräftigen Anschlägen nachziehen
        let tr = finde(x, fs: fs, art: .alle).filter { $0.s > 0.5 }.map { $0.t }
        let ab = tr.map { $0 - anfang - (($0 - anfang) / p).rounded() * p }.filter { abs($0) < 0.045 }.sorted(); if ab.count > 8 { anfang += ab[ab.count / 2] }
        // Eins: Zählzeit mit der meisten Bassenergie
        var su = [Double](repeating: 0, count: 4); var i = 0
        while true { let f = Int((anfang + Double(i) * p) / hopSek); if f + 6 >= k.count { break }; if f >= 2 { su[i % 4] += Double(k[(f - 2)...(f + 6)].max() ?? 0) }; i += 1 }
        let eins = su.indices.max { su[$0] < su[$1] } ?? 0
        return Raster(bpm: best, start: norm(anfang + Double(eins) * p, p * 4), takt: 4, quelle: "geschätzt", abweichung: ab.isEmpty ? 0 : abs(ab[ab.count / 2]))
    }
}
