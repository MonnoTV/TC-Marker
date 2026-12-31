import Foundation
import AVFoundation
import Accelerate

/// Findet heraus, an welcher Stelle eines Videos der Song liegt, über den Ton.
/// Grob über Anschläge in mehreren Bändern (hält Raumklang und Publikum aus), fein über die Wellenform.
enum Gleichlauf {
    struct Ergebnis { var versatz: Double; var sicher: Double; var genau: Bool; var drift: Double; var eindeutig = true; var andere: [Double] = [] }

    // MARK: Ton holen
    /// Tonspur als Mono mit kleiner Samplerate. Liegt danach im Cache, ein ganzer Konzertmitschnitt wird nur einmal gelesen.
    static func videoTon(_ pfad: String, fs: Double) throws -> [Float]? {
        let at = try FileManager.default.attributesOfItem(atPath: pfad), schluessel = "\(pfad)|\(at[.size] ?? 0)|\((at[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(fs)"
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("TC Marker"); try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        var h: UInt64 = 14695981039346656037; for b in schluessel.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let datei = cache.appendingPathComponent("video-\(String(h, radix: 16)).pcm")
        if let d = try? Data(contentsOf: datei), d.count > 2 { return d.withUnsafeBytes { p in let s = p.bindMemory(to: Int16.self); var x = [Float](repeating: 0, count: s.count); vDSP_vflt16(s.baseAddress!, 1, &x, 1, vDSP_Length(s.count)); var k: Float = 1 / 32768; vDSP_vsmul(x, 1, &k, &x, 1, vDSP_Length(x.count)); return x } }
        let asset = AVURLAsset(url: URL(fileURLWithPath: pfad)); guard let spur = asset.tracks(withMediaType: .audio).first else { return nil }
        let leser = try AVAssetReader(asset: asset), aus = AVAssetReaderTrackOutput(track: spur, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: fs, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        aus.alwaysCopiesSampleData = false; guard leser.canAdd(aus) else { throw Fehler(_t("Der Ton im Video lässt sich nicht lesen", "Cannot read the audio of the video")) }; leser.add(aus)
        guard leser.startReading() else { throw Fehler(_t("Der Ton im Video lässt sich nicht lesen", "Cannot read the audio of the video")) }
        var roh: [Int16] = []; roh.reserveCapacity(Int(asset.duration.seconds * fs) + 4096)
        while let b = aus.copyNextSampleBuffer() { guard let bl = CMSampleBufferGetDataBuffer(b) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(b).seconds, soll = Int((t * fs).rounded()), n = CMBlockBufferGetDataLength(bl) / 2; if n == 0 || !t.isFinite { continue }
            var teil = [Int16](repeating: 0, count: n); CMBlockBufferCopyDataBytes(bl, atOffset: 0, dataLength: n * 2, destination: &teil)
            if soll > roh.count + 64 { roh += [Int16](repeating: 0, count: soll - roh.count) } // Lücke oder späterer Start der Tonspur
            let weg = max(0, min(n, -soll)); if soll < 0 && roh.isEmpty { roh += teil[weg...] } else { roh += teil } }
        if leser.status == .failed { throw Fehler(_t("Der Ton im Video lässt sich nicht lesen", "Cannot read the audio of the video")) }
        if roh.isEmpty { return nil }
        roh.withUnsafeBytes { try? Data($0).write(to: datei, options: .atomic) }
        var x = [Float](repeating: 0, count: roh.count); vDSP_vflt16(roh, 1, &x, 1, vDSP_Length(roh.count)); var k: Float = 1 / 32768; vDSP_vsmul(x, 1, &k, &x, 1, vDSP_Length(x.count)); return x
    }
    /// Samplerate teilen, mit Tiefpass davor.
    static func kleiner(_ x: [Float], _ f: Int) -> [Float] {
        if f <= 1 { return x }; let n = f * 16 + 1, m = Double(n - 1) / 2; var h = (0..<n).map { i -> Float in let t = (Double(i) - m) / Double(f) * 0.9, s = t == 0 ? 1 : sin(.pi * t) / (.pi * t); return Float(s * (0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(n - 1)))) }
        var sum: Float = 0; vDSP_sve(h, 1, &sum, vDSP_Length(n)); vDSP_vsdiv(h, 1, &sum, &h, 1, vDSP_Length(n))
        let p = [Float](repeating: 0, count: n / 2) + x + [Float](repeating: 0, count: n / 2 + 1), k = x.count / f; var y = [Float](repeating: 0, count: k); if k == 0 { return y }
        vDSP_desamp(p, vDSP_Stride(f), h, &y, vDSP_Length(k), vDSP_Length(n)); return y
    }

    // MARK: Rechnen
    final class FFT { let lg: vDSP_Length, n: Int, s: FFTSetup
        init(mind: Int) { var l = 4; while 1 << l < mind { l += 1 }; lg = vDSP_Length(l); n = 1 << l; s = vDSP_create_fftsetup(lg, FFTRadix(kFFTRadix2))! }
        deinit { vDSP_destroy_fftsetup(s) }
        /// Kreuzkorrelation: c[k] = Summe a[i] * b[i + k], negative k am Ende des Feldes. Mit `weiss` zählt nur die Phase.
        func korrel(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>, weiss: Bool = false) -> [Float] {
            // a als Realteil, b als Imaginärteil: eine Transformation für beide
            var re = [Float](repeating: 0, count: n), im = [Float](repeating: 0, count: n); for (i, v) in a.enumerated() { re[i] = v }; for (i, v) in b.enumerated() { im[i] = v }
            var cr = [Float](repeating: 0, count: n), ci = [Float](repeating: 0, count: n)
            re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in var z = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!); vDSP_fft_zip(s, &z, 1, lg, FFTDirection(FFT_FORWARD)) } }
            for k in 0..<n { let j = (n - k) & (n - 1); let ar = (re[k] + re[j]) / 2, ai = (im[k] - im[j]) / 2, br = (im[k] + im[j]) / 2, bi = (re[j] - re[k]) / 2
                var x = ar * br + ai * bi, y = ar * bi - ai * br; if weiss { let b = (x * x + y * y).squareRoot() + 1e-9; x /= b; y /= b }; cr[k] = x; ci[k] = y }
            cr.withUnsafeMutableBufferPointer { r in ci.withUnsafeMutableBufferPointer { m in var z = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!); vDSP_fft_zip(s, &z, 1, lg, FFTDirection(FFT_INVERSE)) } }
            var t = 1 / Float(n); vDSP_vsmul(cr, 1, &t, &cr, 1, vDSP_Length(n)); return cr
        }
    }
    static let ecken: [Double] = [50, 110, 220, 450, 900, 1700, 2900, 4800]
    /// Anschläge je Band, 100 pro Sekunde, örtlich auf gleiche Stärke gebracht.
    static func merkmale(_ x: [Float], fs: Double) -> [[Float]] {
        let N = 512, halb = 256, hop = Int(fs / 100), n = max(0, (x.count - N) / hop), nb = ecken.count - 1; if n < 50 { return [] }
        let bins = ecken.map { max(1, Int(($0 / fs * Double(N)).rounded())) }; var e = [Float](repeating: 0, count: n * nb), w = [Float](repeating: 0, count: N); vDSP_hann_window(&w, vDSP_Length(N), Int32(vDSP_HANN_NORM))
        let setup = vDSP_create_fftsetup(9, FFTRadix(kFFTRadix2))!; defer { vDSP_destroy_fftsetup(setup) }
        e.withUnsafeMutableBufferPointer { ep in let eb = ep.baseAddress!
            DispatchQueue.concurrentPerform(iterations: 8) { q in var b = [Float](repeating: 0, count: N), re = [Float](repeating: 0, count: halb), im = re, mag = re
                for f in stride(from: q, to: n, by: 8) {
                    x.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + f * hop, 1, w, 1, &b, 1, vDSP_Length(N)) }
                    re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in var s = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                        b.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(halb)) }; vDSP_fft_zrip(setup, &s, 1, 9, FFTDirection(FFT_FORWARD)); s.imagp[0] = 0; vDSP_zvmags(&s, 1, &mag, 1, vDSP_Length(halb)) } }
                    for k in 0..<nb { var v: Float = 0; for i in bins[k]..<max(bins[k] + 1, bins[k + 1]) { v += mag[i] }; eb[k * n + f] = log10(v + 1e-5) } } } }
        return (0..<nb).map { k in var d = [Float](repeating: 0, count: n); for i in 2..<n { d[i] = max(0, e[k * n + i] - e[k * n + i - 2]) }
            // Mittel und Streuung über 4 s abziehen
            var s1 = [Double](repeating: 0, count: n + 1), s2 = s1; for i in 0..<n { s1[i + 1] = s1[i] + Double(d[i]); s2[i + 1] = s2[i] + Double(d[i]) * Double(d[i]) }
            var o = d; for i in 0..<n { let a = max(0, i - 200), b = min(n, i + 201), c = Double(b - a), m = (s1[b] - s1[a]) / c, v = max(0, (s2[b] - s2[a]) / c - m * m); o[i] = Float((Double(d[i]) - m) / (v.squareRoot() + 0.03)) }; return o }
    }

    /// `versatz`: Videozeit = Songzeit + versatz. Nil, wenn der Song im Video nicht zu finden ist.
    static func finde(song: [Float], video: [Float], fs: Double, protokoll: ((String) -> Void)? = nil) -> Ergebnis? {
        let a = merkmale(song, fs: fs), b = merkmale(video, fs: fs); guard !a.isEmpty, !b.isEmpty else { return nil }
        let na = a[0].count, nb = b[0].count, hop = Double(Int(fs / 100)), f = FFT(mind: na + nb + 1); var c = [Float](repeating: 0, count: f.n)
        for k in a.indices { let q = f.korrel(a[k][...], b[k][...]); vDSP_vadd(c, 1, q, 1, &c, 1, vDSP_Length(f.n)) }
        func summe(_ m: [[Float]]) -> [Double] { let n = m[0].count; var s = [Double](repeating: 0, count: n + 1); for i in 0..<n { var v = 0.0; for k in m.indices { v += Double(m[k][i] * m[k][i]) }; s[i + 1] = s[i] + v }; return s }
        let ea = summe(a), eb = summe(b), mind = max(200, min(1500, min(na, nb) / 2)); var w: [(k: Int, s: Double)] = []
        // Überlappung zählt mit: lange Übereinstimmung schlägt kurzen Zufall
        guard min(na, nb) >= mind, mind - na <= nb - mind else { return nil }
        for k in (mind - na)...(nb - mind) { let i0 = max(0, -k), i1 = min(na, nb - k); if i1 - i0 < mind { continue }; let e = ((ea[i1] - ea[i0]) * (eb[i1 + k] - eb[i0 + k])).squareRoot(); if e < 1 { continue }
            w.append((k, Double(c[k < 0 ? k + f.n : k]) / e * Double(i1 - i0).squareRoot())) }
        guard w.count > 100 else { return nil }
        let streu = (w.reduce(0) { $0 + $1.s * $1.s } / Double(w.count)).squareRoot() + 1e-9
        var best: [(k: Int, s: Double)] = []; for x in w.sorted(by: { $0.s > $1.s }).prefix(4000) { if !best.contains(where: { abs($0.k - x.k) < 8 }) { best.append(x); if best.count == 8 { break } } }
        // Fein: Phasenkorrelation auf bis zu acht Stücken, alle Kandidaten
        let N = 1 << 16, g = FFT(mind: N * 2), weit = Int(fs * 0.05); var fein: [(v: Double, s: Double, z: Double, drift: Double)] = []
        for x in best { let lag = Double(x.k) * hop, li = Int(lag), i0 = max(0, -li) + weit, i1 = min(song.count, video.count - li) - weit, L = min(N, i1 - i0); if L < 8192 { continue }
            let st = min(8, max(1, (i1 - i0) / L)); var sum = [Float](repeating: 0, count: 2 * weit + 1), stuecke: [(t: Double, l: Int, h: Float)] = []
            for j in 0..<st { let p = i0 + (st == 1 ? 0 : (i1 - i0 - L) * j / (st - 1)); let q = g.korrel(song[p..<p + L], video[(p + li)..<(p + li + L)], weiss: true); var m = [Float](repeating: 0, count: 2 * weit + 1); for d in -weit...weit { m[d + weit] = q[d < 0 ? d + g.n : d] }
                vDSP_vadd(sum, 1, m, 1, &sum, 1, vDSP_Length(m.count)); let mi = m.indices.max { m[$0] < m[$1] }!; stuecke.append((Double(p) / fs, mi - weit, m[mi])) }
            var rms: Float = 0; vDSP_rmsqv(sum, 1, &rms, vDSP_Length(sum.count)); let mi = sum.indices.max { sum[$0] < sum[$1] }!, z = Double(sum[mi] / (rms + 1e-12))
            let gut = stuecke.filter { abs(Double($0.l) - Double(mi - weit)) < fs * 0.04 && $0.h > 6 * rms / Float(st) }, drift = gut.count > 2 ? Double(gut.last!.l - gut.first!.l) / fs : 0
            fein.append((lag + Double(mi - weit), x.s / streu, z, drift)); protokoll?(String(format: "  %.3f s  grob %.1f  fein %.1f  Abweichung %+.1f ms  Drift %.1f ms", (lag + Double(mi - weit)) / fs, x.s / streu, z, Double(mi - weit) / fs * 1000, drift * 1000)) }
        guard let erst = best.first else { return nil }; let grob = erst.s / streu
        // Passt die Wellenform, entscheiden darunter die Anschläge: Kopierte Refrains klingen gleich, aber nur eine Stelle passt über die ganze Länge.
        let klar = fein.filter { $0.z > 12 }.sorted { $0.s > $1.s }
        // Grenzen an rund 1000 Testausschnitten ermittelt
        if let e = klar.first, e.s > grob * 0.6, e.s > 4 { let rest = klar.dropFirst().filter { $0.s > e.s * 0.88 }
            protokoll?(String(format: "  klar: grob %.1f fein %.1f, daneben %.1f", e.s, e.z, klar.dropFirst().first?.s ?? 0))
            return Ergebnis(versatz: e.v / fs, sicher: e.s, genau: true, drift: e.drift, eindeutig: rest.isEmpty && (e.s > 8 || e.z > 20), andere: rest.map { $0.v / fs }) }
        let zweit = best.dropFirst().map { $0.s / streu }.max() ?? 0
        protokoll?(String(format: "  grob %.1f, zweitbester %.1f", grob, zweit)); if grob < 7 { return nil }
        // Spitze zwischen den 10-ms-Schritten
        let k = erst.k, m = { (q: Int) -> Double in Double(c[q < 0 ? q + f.n : q]) }, l = m(k - 1), o = m(k), r = m(k + 1), n = l - 2 * o + r, d = abs(n) > 1e-9 ? max(-0.5, min(0.5, 0.5 * (l - r) / n)) : 0
        return Ergebnis(versatz: (Double(k) + d) * hop / fs, sicher: grob, genau: false, drift: 0, eindeutig: grob > 11 && grob > zweit * 1.12, andere: best.dropFirst().filter { $0.s > erst.s * 0.8 }.map { Double($0.k) * hop / fs })
    }
}
