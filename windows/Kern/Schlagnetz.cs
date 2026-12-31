namespace TCMarker;

/// Beurteilt jeden Anschlag als Ganzes: Welche Teile vom Schlagzeug stecken drin? Eins zu eins aus Schlagnetz.swift, Änderungen immer in beiden Dateien machen. Beide lesen ui/schlagnetz.bin.
public sealed class Schlagnetz {
    public static readonly string[] Teile = ["kick", "snare", "hihat", "tom", "becken"];
    static readonly double[] Kanten = [35, 55, 80, 110, 150, 200, 270, 360, 480, 650, 870, 1150, 1500, 2000, 2700, 3600, 4800, 6400, 8500, 11000, 15000]; const int Tief = 7, Nb = 20, Eingaenge = Nb * 6 + 3;
    readonly List<(int aus, int ein, float[] w, float[] b)> gewichte = []; readonly float[] mittel, streuung;

    Schlagnetz(byte[] d) { using var r = new BinaryReader(new MemoryStream(d)); float[] F(int n) { var a = new float[n]; for (int i = 0; i < n; i++) a[i] = r.ReadSingle(); return a; }
        if (r.ReadInt32() != 0x534E4554 || r.ReadInt32() != Eingaenge) throw new InvalidDataException(); mittel = F(Eingaenge); streuung = F(Eingaenge);
        int n = r.ReadInt32(); if (n is < 1 or > 8) throw new InvalidDataException(); for (int i = 0; i < n; i++) { int a = r.ReadInt32(), e = r.ReadInt32(); if (a < 1 || e < 1 || (long)a * e > 1_000_000) throw new InvalidDataException(); gewichte.Add((a, e, F(a * e), F(a))); } }
    public static Schlagnetz? Lade(string pfad) { try { return new Schlagnetz(File.ReadAllBytes(pfad)); } catch (Exception) { return null; } }
    static readonly Lazy<Schlagnetz?> fest = new(() => Lade(Path.Combine(AppContext.BaseDirectory, "ui", "schlagnetz.bin"))); public static Schlagnetz? Fest => fest.Value;

    sealed record Anschlag(int I, float[] X, float[] Laut);
    /// Anschläge über alle Bänder und ihre Merkmale: vorher, Anschlag, 40 bis 80 ms und 120 bis 200 ms danach
    static List<Anschlag> Anschlaege(float[] x, double fs) {
        double ny = fs / 2 - 100; var g = Enumerable.Range(0, Nb).Select(k => (Math.Min(Kanten[k], ny - 200), Math.Min(Kanten[k + 1], ny))).ToArray();
        var e = Analyse.Baender(x, fs, 2048, g[..Tief]).Concat(Analyse.Baender(x, fs, 1024, g[Tief..])).ToArray(); int n = e[0].Length; if (n < 60) return [];
        var q = e.Select(b => Math.Max(Analyse.Quantil(b, .98), 1e-9f)).ToArray(); float gr = q.Max(); var re = q.Select(v => Math.Max(v, gr * 1e-4f)).ToArray();
        var l = e.Select((b, k) => b.Select(v => 10 * MathF.Log10(v / re[k] + 1e-4f)).ToArray()).ToArray(); var profil = re.Select(v => 10 * MathF.Log10(v / gr)).ToArray();
        var o = new float[n];
        foreach (var (a, b) in new[] { (0, 5), (5, 12), (12, 20) }) for (int i = 0; i < n; i++) { float s = 0; for (int k = a; k < b; k++) { float m = -40; for (int j = 3; j <= 8 && i - j >= 0; j++) m = Math.Max(m, l[k][i - j]); s += Math.Max(0, l[k][i] - m); } o[i] = Math.Max(o[i], s / (b - a)); }
        var roh = Analyse.Gipfel(o, i => o[i], 2.5f, 8);
        float Mit(float[] v, int a, int b) { float s = 0, c = 0; for (int j = Math.Clamp(a, 0, n - 1), z = Math.Clamp(b, 0, n - 1); j <= z; j++) { s += v[j]; c++; } return s / Math.Max(1, c); }
        float Gr(float[] v, int a, int b) { float m = -40; for (int j = Math.Clamp(a, 0, n - 1), z = Math.Clamp(b, 0, n - 1); j <= z; j++) m = Math.Max(m, v[j]); return m; }
        var aus = new List<Anschlag>(roh.Count);
        for (int nr = 0; nr < roh.Count; nr++) { int i = roh[nr].i; var v = new float[Eingaenge];
            for (int k = 0; k < Nb; k++) { v[k] = Mit(l[k], i - 9, i - 4); v[Nb + k] = Gr(l[k], i - 1, i + 5); v[2 * Nb + k] = v[Nb + k] - Gr(l[k], i - 9, i - 4); v[3 * Nb + k] = Mit(l[k], i + 8, i + 16); v[4 * Nb + k] = Mit(l[k], i + 24, i + 40); v[5 * Nb + k] = profil[k]; }
            v[6 * Nb] = roh[nr].s; v[6 * Nb + 1] = Math.Min(60, nr > 0 ? i - roh[nr - 1].i : 60); v[6 * Nb + 2] = Math.Min(60, nr + 1 < roh.Count ? roh[nr + 1].i - i : 60);
            float An(int a, int b) { float m = -40; for (int k = a; k < b; k++) m = Math.Max(m, v[Nb + k]); return m; }
            aus.Add(new(i, v, [An(0, 4), Math.Max(An(4, 7), An(12, 17)), An(16, 20), An(1, 7), An(15, 20)])); }
        return aus; }

    /// Netzausgabe vor der Kennlinie
    float[] Rechne(float[] v) { for (int nr = 0; nr < gewichte.Count; nr++) { var (aus, ein, w, b) = gewichte[nr]; var a = (float[])b.Clone(); for (int z = 0; z < aus; z++) { a[z] += Spektrum.Skalar(w.AsSpan(z * ein, ein), v); if (nr + 1 < gewichte.Count) a[z] = Math.Max(0, a[z]); } v = a; } return v; }
    static float Kenn(float v) => 1 / (1 + MathF.Exp(-v));
    /// Im selben Song klingt dasselbe Teil immer ähnlich: Jeder Anschlag hört auf seine ähnlichsten Nachbarn, Ausreißer verschwinden.
    float[][] Urteile(List<Anschlag> l) { int n = l.Count, d = Nb * 3; var x = l.Select(h => h.X.Select((v, k) => Math.Clamp((v - mittel[k]) / streuung[k], -6f, 6f)).ToArray()).ToArray(); var roh = x.Select(Rechne).ToArray(); if (n < 12) return roh.Select(r => r.Select(Kenn).ToArray()).ToArray();
        var m = new float[n * d]; for (int i = 0; i < n; i++) { float s = 0; for (int k = 0; k < d; k++) { float v = x[i][Nb + k]; m[i * d + k] = v; s += v * v; } s = 1 / Math.Max(1e-3f, MathF.Sqrt(s)); for (int k = 0; k < d; k++) m[i * d + k] *= s; }
        var aus = new float[n][]; int K = Math.Min(9, n / 6 + 1);
        Parallel.For(0, n, i => { var nah = new List<(float s, int j)>(K + 1); var mi = m.AsSpan(i * d, d);
            for (int j = 0; j < n; j++) { if (j == i) continue; float s = Spektrum.Skalar(mi, m.AsSpan(j * d, d)); if (s < .8f) continue; if (nah.Count < K) nah.Add((s, j)); else if (s > nah[K - 1].s) nah[K - 1] = (s, j); else continue; for (int p = nah.Count - 1; p > 0 && nah[p].s > nah[p - 1].s; p--) (nah[p], nah[p - 1]) = (nah[p - 1], nah[p]); }
            float g = 1; var u = (float[])roh[i].Clone(); foreach (var (s, j) in nah) { float w = (s - .8f) * 4; g += w; for (int k = 0; k < u.Length; k++) u[k] += roh[j][k] * w; } for (int k = 0; k < u.Length; k++) u[k] = Kenn(u[k] / g); aus[i] = u; });
        return aus; }

    /// Becken und Toms verwechselt das Netz am ehesten, sie müssen sicherer sein
    static readonly double[] Streng = [1.3, 1.1, 1, 1.6, 2];
    /// Stärke 0…1: wie sicher das Teil dabei ist, leise Schläge zählen weniger. Der Regler in der Oberfläche schneidet daran ab.
    public List<Treffer> Finde(float[] x, double fs, int teil) { var l = Anschlaege(x, fs); var u = Urteile(l); var sicher = l.Where((_, i) => u[i][teil] > .5f).Select(h => h.Laut[teil]).ToArray(); float oben = sicher.Length == 0 ? 0 : Analyse.Quantil(sicher, .8); var aus = new List<Treffer>();
        for (int i = 0; i < l.Count; i++) { float p = u[i][teil]; if (p <= .04f) continue; float leise = Math.Clamp((oben - l[i].Laut[teil] - 6) / 18, 0f, 1f); aus.Add(new Treffer(Analyse.Verfeinere(x, fs, l[i].I * Analyse.HopSek), Math.Pow(p, Streng[teil]) * (1 - .6f * leise))); } return aus; }
}
