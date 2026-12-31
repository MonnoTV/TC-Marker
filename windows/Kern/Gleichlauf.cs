namespace TCMarker;

/// Findet über den Ton, an welcher Stelle eines Videos der Song liegt. Aus Gleichlauf.swift übertragen.
public static class Gleichlauf {
    public record Ergebnis(double Versatz, double Sicher, bool Genau, double Drift, bool Eindeutig, double[] Andere);
    static double Rund(double x) => Math.Round(x, MidpointRounding.AwayFromZero);

    /// Samplerate durch f teilen, mit Tiefpass davor.
    public static float[] Kleiner(float[] x, int f) { if (f <= 1) return x; int n = f * 16 + 1; double m = (n - 1) / 2.0; var h = new float[n]; float sum = 0;
        for (int i = 0; i < n; i++) { double t = (i - m) / f * 0.9, s = t == 0 ? 1 : Math.Sin(Math.PI * t) / (Math.PI * t); h[i] = (float)(s * (0.5 - 0.5 * Math.Cos(2 * Math.PI * i / (n - 1)))); sum += h[i]; } for (int i = 0; i < n; i++) h[i] /= sum;
        var p = new float[x.Length + n]; x.CopyTo(p, n / 2); var y = new float[x.Length / f]; Parallel.For(0, (y.Length + 65535) / 65536, b => { for (int k = b * 65536, e = Math.Min(y.Length, k + 65536); k < e; k++) y[k] = Spektrum.Skalar(h, p.AsSpan(k * f, n)); }); return y; }

    /// Beliebige Samplerate auf eine kleinere bringen, stückweise gefüttert. Für den Ton aus Videos.
    public sealed class Raten { readonly double v; readonly int halb, taps; const int Ph = 512; readonly float[][] h; readonly List<short> aus = []; float[] puffer = new float[1 << 16]; int fuell; long basis, naechst;
        public Raten(double ein, double raus) { v = ein / raus; double g = Math.Max(1, v); halb = (int)Math.Ceiling(8 * g); taps = 2 * halb; h = new float[Ph + 1][]; for (int p = 0; p <= Ph; p++) { h[p] = new float[taps]; double sum = 0; var w = new double[taps]; for (int i = 0; i < taps; i++) { double t = i - halb + 1 - (double)p / Ph, a = t / g * 0.9, s = Math.Abs(a) < 1e-9 ? 1 : Math.Sin(Math.PI * a) / (Math.PI * a), u = Math.Abs(t) / halb; w[i] = u >= 1 ? 0 : s * (0.5 + 0.5 * Math.Cos(Math.PI * u)); sum += w[i]; } for (int i = 0; i < taps; i++) h[p][i] = (float)(w[i] / sum); }
            fuell = halb; basis = -halb; }
        public long Eingang => basis + fuell;
        public void Gib(ReadOnlySpan<float> x) { if (fuell + x.Length > puffer.Length) { Rechne(); int weg = (int)Math.Max(0, Math.Min(fuell, (long)Math.Floor(naechst * v) - halb + 1 - basis)); Array.Copy(puffer, weg, puffer, 0, fuell - weg); fuell -= weg; basis += weg; if (fuell + x.Length > puffer.Length) Array.Resize(ref puffer, (fuell + x.Length) * 2); } x.CopyTo(puffer.AsSpan(fuell)); fuell += x.Length; }
        public void Stille(long n) { var leer = new float[(int)Math.Min(n, 32768)]; while (n > 0) { int k = (int)Math.Min(n, leer.Length); Gib(leer.AsSpan(0, k)); n -= k; } }
        void Rechne() { while (true) { double t = naechst * v; long g = (long)Math.Floor(t), a = g - halb + 1 - basis; if (a + taps > fuell) break; float s = a < 0 ? 0 : Spektrum.Skalar(h[(int)Rund((t - g) * Ph)], puffer.AsSpan((int)a, taps)); aus.Add((short)Math.Clamp(s * 32768, -32768, 32767)); naechst++; } }
        public short[] Fertig() { long ende = Eingang; Stille(taps); Rechne(); int n = (int)Math.Min(aus.Count, (long)(ende / v)); return aus.GetRange(0, n).ToArray(); } }

    static float[] Korrel(Fft f, ReadOnlySpan<float> a, ReadOnlySpan<float> b, bool weiss = false) { int n = f.N; var re = new float[n]; var im = new float[n]; a.CopyTo(re); b.CopyTo(im); f.Vor(re, im); var cr = new float[n]; var ci = new float[n];
        for (int k = 0; k < n; k++) { int j = (n - k) & (n - 1); float ar = (re[k] + re[j]) / 2, ai = (im[k] - im[j]) / 2, br = (im[k] + im[j]) / 2, bi = (re[j] - re[k]) / 2, x = ar * br + ai * bi, y = ar * bi - ai * br; if (weiss) { float q = MathF.Sqrt(x * x + y * y) + 1e-9f; x /= q; y /= q; } cr[k] = x; ci[k] = y; }
        f.Rueck(cr, ci); float t = 1f / n; for (int i = 0; i < n; i++) cr[i] *= t; return cr; }
    static readonly double[] Ecken = [50, 110, 220, 450, 900, 1700, 2900, 4800];
    static float[][] Merkmale(float[] x, double fs) { const int N = 512, halb = 256; int hop = (int)(fs / 100), n = Math.Max(0, (x.Length - N) / hop), nb = Ecken.Length - 1; if (n < 50) return [];
        var bins = Ecken.Select(e => Math.Max(1, (int)Rund(e / fs * N))).ToArray(); var ee = Enumerable.Range(0, nb).Select(_ => new float[n]).ToArray(); var w = Spektrum.Hann(N);
        Parallel.For(0, 8, q => { var sp = new Spektrum(N); var b = new float[N]; var mag = new float[halb]; for (int f = q; f < n; f += 8) { for (int i = 0; i < N; i++) b[i] = x[f * hop + i] * w[i]; sp.Energien(b, mag); mag[0] = 0; for (int k = 0; k < nb; k++) { float v = 0; for (int i = bins[k], e = Math.Max(bins[k] + 1, bins[k + 1]); i < e; i++) v += mag[i]; ee[k][f] = MathF.Log10(v + 1e-5f); } } });
        return ee.Select(e => { var d = new float[n]; for (int i = 2; i < n; i++) d[i] = Math.Max(0, e[i] - e[i - 2]); var s1 = new double[n + 1]; var s2 = new double[n + 1]; for (int i = 0; i < n; i++) { s1[i + 1] = s1[i] + d[i]; s2[i + 1] = s2[i] + (double)d[i] * d[i]; }
            var o = new float[n]; for (int i = 0; i < n; i++) { int a = Math.Max(0, i - 200), b = Math.Min(n, i + 201); double c = b - a, m = (s1[b] - s1[a]) / c, v = Math.Max(0, (s2[b] - s2[a]) / c - m * m); o[i] = (float)((d[i] - m) / (Math.Sqrt(v) + 0.03)); } return o; }).ToArray(); }

    public static Ergebnis? Finde(float[] song, float[] video, double fs) {
        var a = Merkmale(song, fs); var b = Merkmale(video, fs); if (a.Length == 0 || b.Length == 0) return null; int na = a[0].Length, nb = b[0].Length; double hop = (int)(fs / 100); var f = new Fft(na + nb + 1); var c = new float[f.N];
        foreach (var q in Enumerable.Range(0, a.Length).AsParallel().Select(k => Korrel(f, a[k], b[k]))) for (int i = 0; i < c.Length; i++) c[i] += q[i];
        static double[] Summe(float[][] m) { int n = m[0].Length; var s = new double[n + 1]; for (int i = 0; i < n; i++) { double v = 0; foreach (var q in m) v += q[i] * q[i]; s[i + 1] = s[i] + v; } return s; }
        var ea = Summe(a); var eb = Summe(b); int mind = Math.Max(200, Math.Min(1500, Math.Min(na, nb) / 2)); if (Math.Min(na, nb) < mind || mind - na > nb - mind) return null; var w = new List<(int k, double s)>();
        for (int k = mind - na; k <= nb - mind; k++) { int i0 = Math.Max(0, -k), i1 = Math.Min(na, nb - k); if (i1 - i0 < mind) continue; double e = Math.Sqrt((ea[i1] - ea[i0]) * (eb[i1 + k] - eb[i0 + k])); if (e < 1) continue; w.Add((k, c[k < 0 ? k + f.N : k] / e * Math.Sqrt(i1 - i0))); }
        if (w.Count <= 100) return null; double streu = Math.Sqrt(w.Sum(q => q.s * q.s) / w.Count) + 1e-9; var best = new List<(int k, double s)>(); foreach (var q in w.OrderByDescending(q => q.s).Take(4000)) if (!best.Any(z => Math.Abs(z.k - q.k) < 8)) { best.Add(q); if (best.Count == 8) break; }
        const int N = 1 << 16; var g = new Fft(N * 2); int weit = (int)(fs * 0.05); var fein = new List<(double v, double s, double z, double drift)>();
        foreach (var q in best) { double lag = q.k * hop; int li = (int)lag, i0 = Math.Max(0, -li) + weit, i1 = Math.Min(song.Length, video.Length - li) - weit, L = Math.Min(N, i1 - i0); if (L < 8192) continue; int st = Math.Min(8, Math.Max(1, (i1 - i0) / L)); var sum = new float[2 * weit + 1]; var stuecke = new List<(int l, float h)>();
            for (int j = 0; j < st; j++) { int p = i0 + (st == 1 ? 0 : (int)((long)(i1 - i0 - L) * j / (st - 1))); var r = Korrel(g, song.AsSpan(p, L), video.AsSpan(p + li, L), true); int mj = 0; float mh = float.MinValue; for (int d = -weit; d <= weit; d++) { float v = r[d < 0 ? d + g.N : d]; sum[d + weit] += v; if (v > mh) { mh = v; mj = d + weit; } } stuecke.Add((mj - weit, mh)); }
            float rms = 0; int mi = 0; for (int i = 0; i < sum.Length; i++) { rms += sum[i] * sum[i]; if (sum[i] > sum[mi]) mi = i; } rms = MathF.Sqrt(rms / sum.Length); double zz = sum[mi] / (rms + 1e-12f); var gut = stuecke.Where(t => Math.Abs((double)t.l - (mi - weit)) < fs * 0.04 && t.h > 6 * rms / st).ToArray();
            fein.Add((lag + (mi - weit), q.s / streu, zz, gut.Length > 2 ? (gut[^1].l - gut[0].l) / fs : 0)); }
        if (best.Count == 0) return null; double grob = best[0].s / streu; var klar = fein.Where(q => q.z > 12).OrderByDescending(q => q.s).ToArray();
        if (klar.Length > 0 && klar[0].s > grob * 0.6 && klar[0].s > 4) { var e = klar[0]; var rest = klar.Skip(1).Where(q => q.s > e.s * 0.88).ToArray(); return new Ergebnis(e.v / fs, e.s, true, e.drift, rest.Length == 0 && (e.s > 8 || e.z > 20), rest.Select(q => q.v / fs).ToArray()); }
        if (grob < 7) return null; double zweit = best.Count > 1 ? best.Skip(1).Max(q => q.s / streu) : 0; double Mm(int q) => c[q < 0 ? q + f.N : q]; int kk = best[0].k; double l0 = Mm(kk - 1), o0 = Mm(kk), r0 = Mm(kk + 1), n0 = l0 - 2 * o0 + r0, dd = Math.Abs(n0) > 1e-9 ? Math.Max(-0.5, Math.Min(0.5, 0.5 * (l0 - r0) / n0)) : 0;
        return new Ergebnis((kk + dd) * hop / fs, grob, false, 0, grob > 11 && grob > zweit * 1.12, best.Skip(1).Where(q => q.s > best[0].s * 0.8).Select(q => q.k * hop / fs).ToArray()); }
}
