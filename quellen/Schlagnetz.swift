import Foundation
import Accelerate

/// Beurteilt jeden Anschlag als Ganzes: Welche Teile vom Schlagzeug stecken drin? Kleines Netz.
/// Dieselbe Rechnung steht in windows/Kern/Schlagnetz.cs, beide lesen ui/schlagnetz.bin.
final class Schlagnetz {
    static let teile = ["kick", "snare", "hihat", "tom", "becken"]
    static let kanten: [Double] = [35, 55, 80, 110, 150, 200, 270, 360, 480, 650, 870, 1150, 1500, 2000, 2700, 3600, 4800, 6400, 8500, 11000, 15000], tief = 7, nb = 20
    static let eingaenge = nb * 6 + 3
    private var gewichte: [(aus: Int, ein: Int, w: [Float], b: [Float])] = [], mittel: [Float] = [], streuung: [Float] = []

    init?(_ d: Data) {
        var o = 0; func i() -> Int { defer { o += 4 }; return o + 4 <= d.count ? Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: Int32.self) }) : -1 }
        func f(_ n: Int) -> [Float]? { guard n >= 0, o + 4 * n <= d.count else { return nil }; defer { o += 4 * n }; return d.withUnsafeBytes { p in (0..<n).map { p.loadUnaligned(fromByteOffset: o + 4 * $0, as: Float.self) } } }
        guard i() == 0x534E4554, i() == Self.eingaenge, let m = f(Self.eingaenge), let s = f(Self.eingaenge) else { return nil }; mittel = m; streuung = s
        let n = i(); guard n > 0, n < 9 else { return nil }; for _ in 0..<n { let a = i(), e = i(); guard a > 0, e > 0, let w = f(a * e), let b = f(a) else { return nil }; gewichte.append((a, e, w, b)) } }
    static let fest: Schlagnetz? = (Bundle.main.resourceURL?.appendingPathComponent("ui/schlagnetz.bin")).flatMap { try? Data(contentsOf: $0) }.flatMap { Schlagnetz($0) }

    struct Anschlag { var i: Int; var x: [Float]; var laut: [Float] }
    /// Anschläge über alle Bänder und ihre Merkmale: vorher, Anschlag, 40 bis 80 ms und 120 bis 200 ms danach
    static func anschlaege(_ x: [Float], fs: Double) -> [Anschlag] {
        let ny = fs / 2 - 100, g = (0..<nb).map { (min(kanten[$0], ny - 200), min(kanten[$0 + 1], ny)) }
        let e = Analyse.baender(x, fs: fs, fenster: 2048, Array(g[0..<tief])) + Analyse.baender(x, fs: fs, Array(g[tief...])), n = e[0].count; if n < 60 { return [] }
        let q = e.map { max(Analyse.quantil($0, 0.98), 1e-9) }, gr = q.max()!, ref = q.map { max($0, gr * 1e-4) }
        let l = (0..<nb).map { b in e[b].map { 10 * log10f($0 / ref[b] + 1e-4) } }, profil = (0..<nb).map { 10 * log10f(ref[$0] / gr) }
        var o = [Float](repeating: 0, count: n)
        for (a, b) in [(0, 5), (5, 12), (12, 20)] { for i in 0..<n { var s: Float = 0
            for k in a..<b { var m: Float = -40; for j in 3...8 where i - j >= 0 { m = max(m, l[k][i - j]) }; s += max(0, l[k][i] - m) }; o[i] = max(o[i], s / Float(b - a)) } }
        let roh = Analyse.gipfel(o, { o[$0] }, min: 2.5, abstand: 8)
        func mit(_ v: [Float], _ a: Int, _ b: Int) -> Float { var s: Float = 0, c: Float = 0; for j in min(n - 1, max(0, a))...min(n - 1, max(0, b)) { s += v[j]; c += 1 }; return s / max(1, c) }
        func gr2(_ v: [Float], _ a: Int, _ b: Int) -> Float { var m: Float = -40; for j in min(n - 1, max(0, a))...min(n - 1, max(0, b)) { m = max(m, v[j]) }; return m }
        return roh.enumerated().map { (nr, r) in let i = r.i; var v = [Float](); v.reserveCapacity(eingaenge)
            for k in 0..<nb { v.append(mit(l[k], i - 9, i - 4)) }
            for k in 0..<nb { v.append(gr2(l[k], i - 1, i + 5)) }
            for k in 0..<nb { v.append(gr2(l[k], i - 1, i + 5) - gr2(l[k], i - 9, i - 4)) }
            for k in 0..<nb { v.append(mit(l[k], i + 8, i + 16)) }
            for k in 0..<nb { v.append(mit(l[k], i + 24, i + 40)) }
            v += profil; v.append(r.s); v.append(Float(min(60, nr > 0 ? i - roh[nr - 1].i : 60))); v.append(Float(min(60, nr + 1 < roh.count ? roh[nr + 1].i - i : 60)))
            func an(_ a: Int, _ b: Int) -> Float { var m: Float = -40; for k in a..<b { m = max(m, v[nb + k]) }; return m }
            return Anschlag(i: i, x: v, laut: [an(0, 4), max(an(4, 7), an(12, 17)), an(16, 20), an(1, 7), an(15, 20)]) } }

    private func norm(_ x: [Float]) -> [Float] { (0..<x.count).map { max(-6, min(6, (x[$0] - mittel[$0]) / streuung[$0])) } }
    /// Netzausgabe vor der Kennlinie
    private func rechne(_ x: [Float]) -> [Float] {
        var v = x
        for (nr, g) in gewichte.enumerated() { var a = g.b; g.w.withUnsafeBufferPointer { w in v.withUnsafeBufferPointer { q in for z in 0..<g.aus { var s: Float = 0; vDSP_dotpr(w.baseAddress! + z * g.ein, 1, q.baseAddress!, 1, &s, vDSP_Length(g.ein)); a[z] += s } } }
            v = nr + 1 < gewichte.count ? a.map { max(0, $0) } : a }
        return v }
    /// Im selben Song klingt dasselbe Teil immer ähnlich: Jeder Anschlag hört auf seine ähnlichsten Nachbarn, Ausreißer verschwinden.
    func urteile(_ l: [Anschlag]) -> [[Float]] {
        let x = l.map { norm($0.x) }, roh = x.map(rechne), a = Self.nb, b = Self.nb * 4, d = b - a, n = l.count; if n < 12 { return roh.map { $0.map { 1 / (1 + expf(-$0)) } } }
        var m = [Float](repeating: 0, count: n * d); for i in 0..<n { var s: Float = 0; for k in 0..<d { let v = x[i][a + k]; m[i * d + k] = v; s += v * v }; s = 1 / max(1e-3, s.squareRoot()); for k in 0..<d { m[i * d + k] *= s } }
        var aus = [[Float]](repeating: [], count: n); let sp = NSLock(), K = min(9, n / 6 + 1)
        m.withUnsafeBufferPointer { mp in let p = mp.baseAddress!; DispatchQueue.concurrentPerform(iterations: 8) { t in var teil: [(Int, [Float])] = []
            for i in stride(from: t, to: n, by: 8) { var nah: [(Float, Int)] = []
                for j in 0..<n where j != i { var s: Float = 0; vDSP_dotpr(p + i * d, 1, p + j * d, 1, &s, vDSP_Length(d)); if s < 0.8 { continue }; if nah.count < K { nah.append((s, j)); nah.sort { $0.0 > $1.0 } } else if s > nah[K - 1].0 { nah[K - 1] = (s, j); nah.sort { $0.0 > $1.0 } } }
                var g: Float = 1, u = roh[i]; for (s, j) in nah { let w = (s - 0.8) * 4; g += w; for k in 0..<u.count { u[k] += roh[j][k] * w } }; teil.append((i, u.map { 1 / (1 + expf(-$0 / g)) })) }
            sp.lock(); for (i, u) in teil { aus[i] = u }; sp.unlock() } }
        return aus }

    /// Stärke 0…1: wie sicher das Teil dabei ist, leise Schläge zählen weniger. Der Regler in der Oberfläche schneidet daran ab.
    func finde(_ x: [Float], fs: Double, teil: Int) -> [Treffer] {
        { let l = Self.anschlaege(x, fs: fs); return Self.staerken(Array(zip(l, urteile(l).map { $0[teil] })), teil) }().map { Treffer(t: Analyse.verfeinere(x, fs: fs, um: Double($0.i) * Analyse.hopSek), s: $0.s) } }
    /// Becken und Toms verwechselt das Netz am ehesten, sie müssen sicherer sein
    static let streng: [Double] = [1.3, 1.1, 1, 1.6, 2]
    static func staerken(_ q: [(Anschlag, Float)], _ teil: Int) -> [(i: Int, s: Double)] {
        let l = q.map { (a: $0.0, p: $0.1) }, sicher = l.filter { $0.p > 0.5 }.map { $0.a.laut[teil] }, oben = sicher.isEmpty ? 0 : Analyse.quantil(sicher, 0.8)
        return l.filter { $0.p > 0.04 }.map { h in let leise = max(0, min(1, (oben - h.a.laut[teil] - 6) / 18)); return (h.a.i, pow(Double(h.p), streng[teil]) * Double(1 - 0.6 * leise)) } }
}
