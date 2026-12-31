namespace TCMarker;

public record struct Treffer(double T, double S);
public record struct Raster(double Bpm, double Start, string Quelle, double Abweichung);

/// Findet Anschläge und Tempo. Eins zu eins aus Analyse.swift übertragen, Änderungen immer in beiden Dateien machen.
public static class Analyse {
    const int N = 2048; internal const double HopSek = 0.005;
    static double Rund(double x) => Math.Round(x, MidpointRounding.AwayFromZero);

    internal static float[][] Baender(float[] x, double fs, int fenster, params (double a, double b)[] grenzen) {
        double hop = fs * HopSek; int n = Math.Max(0, (int)(x.Length / hop)), halb = N / 2, nb = grenzen.Length;
        var bins = grenzen.Select(g => { int a = Math.Min(halb - 2, Math.Max(1, (int)Rund(g.a / fs * N))); return (a, b: Math.Max(a + 1, Math.Min(halb - 1, (int)Rund(g.b / fs * N)))); }).ToArray();
        var aus = grenzen.Select(_ => new float[n]).ToArray(); var w = Spektrum.Hann(fenster); const int teile = 8;
        Parallel.For(0, teile, q => { var sp = new Spektrum(N); var buf = new float[N]; var mag = new float[halb];
            for (int f = q; f < n; f += teile) { int start = (int)(f * hop) - fenster / 2; Array.Clear(buf); for (int i = Math.Max(0, -start), e = Math.Min(fenster, x.Length - start); i < e; i++) buf[i] = x[start + i] * w[i];
                sp.Energien(buf, mag); for (int k = 0; k < nb; k++) { float v = 0; for (int i = bins[k].a; i < bins[k].b; i++) v += mag[i]; aus[k][f] = v; } } });
        return aus; }
    internal static float Quantil(float[] x, double q) { if (x.Length == 0) return 0; var s = (float[])x.Clone(); Array.Sort(s); return s[Math.Min(s.Length - 1, (int)(s.Length * q))]; }
    static (float[] d, float[] db) Anstieg(float[] e) { float spitze = Math.Max(Quantil(e, 0.995), 1e-12f), boden = spitze * 1e-4f; var db = new float[e.Length]; var d = new float[e.Length]; for (int i = 0; i < e.Length; i++) db[i] = 10 * MathF.Log10((e[i] + boden) / spitze);
        for (int i = 0; i < e.Length; i++) { float m = -40; for (int j = 3; j <= 9; j++) m = Math.Max(m, i - j >= 0 ? db[i - j] : -40); d[i] = Math.Max(0, db[i] - m); } return (d, db); }
    internal static List<(int i, float s)> Gipfel(float[] d, Func<int, float> staerke, float schwelle, int abstand) { var aus = new List<(int i, float s)>();
        for (int i = 1; i < d.Length - 1; i++) { if (!(d[i] > schwelle && d[i] >= d[i - 1] && d[i] > d[i + 1])) continue; float s = staerke(i); if (s <= 0) continue; if (aus.Count > 0 && i - aus[^1].i < abstand) { if (s > aus[^1].s) aus[^1] = (i, s); } else aus.Add((i, s)); } return aus; }
    internal static double Verfeinere(float[] x, double fs, double t) { int a = Math.Max(0, (int)((t - 0.030) * fs)), e = Math.Min(x.Length, (int)((t + 0.015) * fs)), b = Math.Max(1, (int)(fs * 0.001)); if (e - a < 4 * b) return t;
        var h = new List<float>(); for (int i = a; i + b <= e; i += b) { float v = 0; for (int j = 0; j < b; j++) v += x[i + j] * x[i + j]; h.Add(v / b); }
        int best = 0; float bw = -1, sp = (h.Count > 0 ? h.Max() : 0) * 0.02f + 1e-12f;
        for (int k = 0; k < h.Count - 3; k++) { float nach = (h[k] + h[k + 1] + h[k + 2]) / 3, vor = 0; for (int q = Math.Max(0, k - 5); q < k; q++) vor += h[q]; vor /= Math.Max(1, Math.Min(5, k)); float r = nach * MathF.Log2((nach + sp) / (vor + sp)); if (r > bw) { bw = r; best = k; } }
        return bw <= 0 ? t : (a + best * b) / fs; }

    public static List<Treffer> Finde(float[] x, double fs, string art) {
        if (x.Length < (int)(fs * 0.1)) return []; double ny = fs / 2 - 100;
        var ti = Baender(x, fs, 2048, (35, 105), (160, 320), (75, 220)); var ho = Baender(x, fs, 1024, (2000, 5000), (2500, 8000), (8000, Math.Min(16000, ny)), (40, Math.Min(16000, ny)));
        var (kB, bB, rausch) = (ti[0], ti[1], ho[1]); var k = Anstieg(kB); var b = Anstieg(bB); var kl = Anstieg(ho[0]); var r = Anstieg(rausch); var h = Anstieg(ho[2]); var a = Anstieg(ho[3]);
        static float Fm(float[] v, int i, int vor, int nach) { float m = -99; for (int j = Math.Max(0, i - vor), e = Math.Min(v.Length - 1, i + nach); j <= e; j++) m = Math.Max(m, v[j]); return m; }
        static float Mittel(float[] v, int i, int von, int bis) { float m = 0, c = 0; for (int j = Math.Max(0, i + von); j <= i + bis && j < v.Length; j++) { m += v[j]; c++; } return c > 0 ? m / c : -40; }
        static float Norm(float db, float tiefst) => Math.Max(0, Math.Min(1, 1 + db / -tiefst));
        List<(int i, float s)> roh;
        switch (art) {
            case "kick": roh = Gipfel(k.d, i => { float p = Fm(k.db, i, 1, 8), an = Fm(k.d, i, 2, 6), tomig = Fm(b.db, i, 1, 8) - p, schlag = Fm(kl.d, i, 4, 4); return Norm(p, -24) * Math.Min(1, an / 14) * (tomig > 6 ? 0.45f : 1) * (0.7f + 0.3f * Math.Min(1, schlag / 12)); }, 4, 16); break;
            case "snare": roh = Gipfel(r.d, i => { float p = Fm(r.db, i, 1, 5), an = Fm(r.d, i, 2, 3), et = 0, er = 0; for (int j = i; j <= Math.Min(kB.Length - 1, i + 8); j++) { et += kB[j]; er += rausch[j] + bB[j] * 0.5f; }
                    float hell = 10 * MathF.Log10((er + 1e-12f) / (et + 1e-12f)), koerper = Fm(b.d, i, 4, 6), kp = Fm(b.db, i, 2, 8), nach = Mittel(r.db, i, 5, 14) - p; if (koerper < 5 || kp < -20) return 0;
                    return Norm(p, -20) * Math.Min(1, an / 12) * Math.Min(1, koerper / 12) * Math.Max(0.15f, Math.Min(1, 1.35f + nach / 14)) * Math.Max(0.1f, Math.Min(1, (hell + 14) / 10)); }, 4, 16); break;
            case "hihat": roh = Gipfel(h.d, i => Norm(Fm(h.db, i, 1, 3), -30) * Math.Min(1, Fm(h.d, i, 1, 2) / 8), 2.5f, 12); break;
            case "tom": { var t = Anstieg(ti[2]); roh = Gipfel(t.d, i => { float p = Fm(t.db, i, 1, 8), halt = Mittel(t.db, i, 20, 34) - p, teppich = Fm(r.db, i, 2, 6), kick = Fm(k.db, i, 1, 8); if (kick - p > 5) return 0; return Norm(p, -20) * Math.Min(1, Fm(t.d, i, 2, 6) / 12) * Math.Max(0, Math.Min(1, 1.6f + halt / 9)) * (teppich > -6 ? 0.5f : 1); }, 4, 16); break; }
            case "becken": roh = Gipfel(h.d, i => { float p = Fm(h.db, i, 1, 5), lang = Mittel(h.db, i, 50, 90) - p, vorher = Mittel(h.db, i, -20, -5); return Norm(p, -14) * Math.Max(0, Math.Min(1, 1.7f + lang / 7)) * Math.Min(1, Math.Max(0, p - vorher) / 9); }, 3, 50); break;
            default: roh = Gipfel(a.d, i => Norm(Fm(a.db, i, 1, 5), -30) * Math.Min(1, Fm(a.d, i, 2, 3) / 10), 3, 14); break; }
        float mx = Math.Max(Quantil(roh.Select(q => q.s).ToArray(), 0.9), 0.05f); return roh.Select(q => new Treffer(Verfeinere(x, fs, q.i * HopSek), Math.Min(1, q.s / mx))).ToList(); }

    // Beatgrid
    static readonly double[] Teiler = [1, 2, 3, 4, 1.5, 0.5];
    public static Raster? AusClick(float[] x, double fs, double? tipp) {
        var t = Finde(x, fs, "alle").Where(q => q.S > 0.25).Select(q => q.T).ToArray(); if (t.Length < 16) return null; var ab = t.Skip(1).Zip(t, (p1, p0) => p1 - p0).Order().ToArray(); double p = ab[ab.Length / 2];
        if (tipp is double tp) foreach (var f in Teiler) if (Math.Abs(60 / (p * f) - tp) < tp * 0.03) { p *= f; break; }
        while (60 / p > 200) p *= 2; while (60 / p < 60) p /= 2; if (Gerade(t, p) is not var (ga, gb, gf)) return null;
        var sum = new double[4, 3];
        foreach (var z in t) { int i = (int)Rund((z - ga) / gb); if (Math.Abs(z - ga - i * gb) > 0.02 || i < 0) continue; int s = (int)(z * fs), e = Math.Min(x.Length, s + (int)(fs * 0.03)); if (e - s < 100) continue; double en = 0, nd = 0; for (int q = s + 1; q < e; q++) { en += x[q] * x[q]; if (x[q] < 0 != x[q - 1] < 0) nd++; } sum[i % 4, 0] += Math.Log(en + 1e-9); sum[i % 4, 1] += nd; sum[i % 4, 2]++; }
        double M(int i, int j) => sum[i, j] / Math.Max(1, sum[i, 2]); int eins = 0; double best = 0;
        for (int i = 0; i < 4; i++) { double a0 = 0, a1 = 0; for (int q = 0; q < 4; q++) if (q != i) { a0 += M(q, 0); a1 += M(q, 1); } double d = Math.Abs(M(i, 0) - a0 / 3) + Math.Abs(M(i, 1) - a1 / 3) / 8; if (d > best) { best = d; eins = i; } }
        return new Raster(60 / gb, NormS(ga + (best > 0.35 ? eins : 0) * gb, gb * 4), "Click", gf); }
    static double NormS(double s, double p) { double r = s % p; return r < -0.02 ? r + p : r > p - 0.02 ? r - p : r; }
    static (double a, double b, double f)? Gerade(double[] t, double p0) { double a = t[0], b = p0;
        foreach (var grenze in new[] { 16.0, 48, 128, 400, 1e9 }) for (int w = 0; w < 3; w++) { double sx = 0, sy = 0, sxx = 0, sxy = 0, n = 0; foreach (var z in t) { double k = Rund((z - a) / b); if (k > grenze) break; if (Math.Abs(z - a - k * b) > b * 0.12) continue; sx += k; sy += z; sxx += k * k; sxy += k * z; n++; }
            double d = n * sxx - sx * sx; if (n < 6 || d == 0) return null; b = (n * sxy - sx * sy) / d; a = (sy - b * sx) / n; }
        var f = t.Select(z => Math.Abs(z - a - Rund((z - a) / b) * b)).Where(q => q < b * 0.12).Order().ToArray(); return f.Length == 0 ? null : (a, b, f[f.Length / 2]); }
    public static Raster? AusMusik(float[] x, double fs, double? tipp) {
        var bb = Baender(x, fs, 1024, (40, Math.Min(16000, fs / 2 - 100)), (35, 110), (2000, 7000)); var a = Anstieg(bb[0]).d; var k = Anstieg(bb[1]).d; var sn = Anstieg(bb[2]).d; if (a.Length < 800) return null;
        var o = new float[a.Length]; float mw = 0; for (int i = 0; i < o.Length; i++) { o[i] = Math.Min(14, a[i]) + Math.Min(14, k[i]) * 0.7f + Math.Min(14, sn[i]) * 0.5f; mw += o[i]; } mw /= o.Length; for (int i = 0; i < o.Length; i++) o[i] -= mw;
        (double g, double ph) Kamm(double bpm) { double g = 0, ph = 0; foreach (var (h, w) in new[] { (1.0, 1.0), (2.0, 0.6), (4.0, 0.3) }) { double om = 2 * Math.PI * bpm / 60 * h * HopSek, re = 0, im = 0, cr = 1, ci = 0, dr = Math.Cos(om), di = Math.Sin(om); foreach (var v in o) { re += v * cr; im += v * ci; double n = cr * dr - ci * di; ci = cr * di + ci * dr; cr = n; } g += w * Math.Sqrt(re * re + im * im); if (h == 1) ph = Math.Atan2(im, re); } return (g, ph); }
        double best = 0, bw = -1, von = tipp * 0.985 ?? 70, bis = tipp * 1.015 ?? 180; int schritte = (int)((bis - von) / 0.05 + 1e-6) + 1; var erg = new double[schritte];
        Parallel.For(0, schritte, i => { double b = von + i * 0.05; erg[i] = Kamm(b).g * (tipp == null ? Math.Exp(-0.5 * Math.Pow(Math.Log2(b / 122) / 0.6, 2)) : 1); }); for (int i = 0; i < schritte; i++) if (erg[i] > bw) { bw = erg[i]; best = von + i * 0.05; }
        foreach (var sch in new[] { 0.01, 0.002 }) { double m = best; bw = -1; for (int i = -8; i <= 8; i++) { double c = m + i * sch, w = Kamm(c).g; if (w > bw) { bw = w; best = c; } } }
        if (Math.Abs(best - Rund(best)) < 0.04) best = Rund(best); double p = 60 / best, anfang = Kamm(best).ph / (2 * Math.PI) * p; if (anfang < 0) anfang += p;
        var ab = Finde(x, fs, "alle").Where(q => q.S > 0.5).Select(q => q.T - anfang - Rund((q.T - anfang) / p) * p).Where(q => Math.Abs(q) < 0.045).Order().ToArray(); if (ab.Length > 8) anfang += ab[ab.Length / 2];
        var su = new double[4]; for (int i = 0; ; i++) { int f = (int)((anfang + i * p) / HopSek); if (f + 6 >= k.Length) break; if (f >= 2) { float m = 0; for (int j = f - 2; j <= f + 6; j++) m = Math.Max(m, k[j]); su[i % 4] += m; } }
        int eins = 0; for (int i = 1; i < 4; i++) if (su[i] > su[eins]) eins = i; return new Raster(best, NormS(anfang + eins * p, p * 4), "geschätzt", ab.Length == 0 ? 0 : Math.Abs(ab[ab.Length / 2])); }
}
