namespace TCMarker;

/// Mischt alle Stems samplegenau und schreibt LTC auf einen eigenen Kanal. Kennt kein Audiogerät, das macht `Ausgabe`.
public sealed class Mischer { readonly object sperre = new(); Stem[] stems = []; float[] gain = [], ziel = []; readonly float[] l = new float[8192], r = new float[8192], ltc = new float[160]; int ltcFrame = int.MinValue; long pos, uhrPos; double uhrHost; bool spielt, stoppt; float gesamt;
    // Vorgemerkter Sprung (Marker Mode): läuft samplegenau beim Mischen. Bis er hörbar ist, gilt noch die alte Uhr.
    long sprungBei = long.MaxValue, sprungNach, blende = long.MinValue, altPos, letztBei, letztNach, dannBei = long.MaxValue, dannNach; double altHost, altBis; bool umlenken;
    public double Rate { get; private set; } = 44100; public long Laenge { get; private set; }
    public int MusikKanal, LtcKanal = 1, Fps = 30; public bool LtcAn; /// LTC rein auf LTC raus, auch wenn nichts läuft
    public volatile bool LtcLink; public Func<LtcQuelle?> LtcVon = () => null; Weitergabe weiter = new(); readonly float[] ltcW = new float[160];
    public float LtcPegel = 0.35f, Lautstaerke = 1; public double Versatz;
    public Mischer() { new Thread(() => { while (true) { Thread.Sleep(500); Vorladen(null); } }) { IsBackground = true, Name = "Vorladen" }.Start(); }
    void Vorladen(long? von) { Stem[] s; long p; bool an; lock (sperre) (s, p, an) = (stems, pos, spielt); if (an || von != null) foreach (var x in s) x.Vorladen(von ?? p, (long)(Rate * 4)); }
    public void Setze(Stem[] neu, float[] g, double rate) { lock (sperre) { stems = neu; gain = (float[])g.Clone(); ziel = (float[])g.Clone(); Laenge = neu.Length == 0 ? 0 : neu.Max(s => s.Aus); spielt = stoppt = false; pos = 0; gesamt = 0; uhrHost = 0; Rate = rate; sprungBei = dannBei = long.MaxValue; umlenken = false; blende = long.MinValue; altHost = 0; } }
    /// Tracks verschieben und schneiden, auch im Lauf. Je Stem [ab, von, bis]
    public void Lege(Stem?[] alle, double[][] lage) { long p; lock (sperre) { for (int i = 0; i < Math.Min(alle.Length, lage.Length); i++) if (lage[i].Length == 3) alle[i]?.Lege(lage[i][0], lage[i][1], lage[i][2]); Laenge = stems.Length == 0 ? 0 : stems.Max(s => s.Aus); p = pos; } Vorladen(p); }
    public void Gains(float[] g) { lock (sperre) for (int i = 0; i < Math.Min(ziel.Length, g.Length); i++) ziel[i] = g[i]; }
    public void Start(double sek) { long p = (long)(sek * Rate); Vorladen(p); lock (sperre) { pos = p; spielt = true; stoppt = false; uhrHost = 0; ltcFrame = int.MinValue; sprungBei = dannBei = long.MaxValue; umlenken = false; blende = long.MinValue; altHost = 0; } }
    public void Stop() { lock (sperre) { sprungBei = dannBei = long.MaxValue; umlenken = false; if (spielt) stoppt = true; } }
    /// Im Lauf bei `bei` nach `nach` springen (Songzeit in Sekunden). Ohne `bei`: vorgemerkten Sprung vergessen.
    /// `von` ist die Stelle, an der die Oberfläche gerade steht. Kurz vor der Eins ist der Ton schon gesprungen, zu hören ist aber noch die alte Stelle: Dann lenkt er sofort um, im Takt, und auf Wunsch ganz zurück.
    public void Springe(double? bei, double nach, double von) { long? b = bei is double x ? (long)Math.Round(x * Rate) : null; long z = (long)Math.Round(nach * Rate); if (b != null) Vorladen(z);
        lock (sperre) { if (!spielt || stoppt) return; dannBei = long.MaxValue; double jetzt = Zeit.Jetzt; double Hier(long p, double h) => p / Rate + jetzt - h;
            if (altHost == 0 || jetzt >= altBis + .1 || Math.Abs(von - Hier(altPos, altHost)) >= Math.Abs(von - Hier(uhrPos, uhrHost))) { sprungBei = b ?? long.MaxValue; sprungNach = z; return; }
            long alt = letztBei + pos - letztNach; umlenken = true; sprungBei = pos; if (b <= alt) sprungNach = z + alt - b.Value; else { sprungNach = alt; if (b != null) { dannBei = b.Value; dannNach = z; } } } }
    /// Hörbare Songzeit und der Zeitpunkt dazu
    public (double zeit, double host, bool spielt) Uhr() { lock (sperre) return altHost != 0 && Zeit.Jetzt < altBis ? (altPos / Rate, altHost, spielt && !stoppt) : uhrHost == 0 ? (pos / Rate, Zeit.Jetzt, spielt && !stoppt) : (uhrPos / Rate, uhrHost, spielt && !stoppt); }
    /// Füllt `n` Frames verschachtelt mit `k` Kanälen. `hoerbar`: Zeitpunkt, an dem das erste Sample aus dem Gerät kommt.
    public void Rendere(Span<float> aus, int n, int k, double hoerbar) { aus.Clear(); var ganz = aus; int alle = n; double ab = hoerbar; while (n > 0) { int m = Math.Min(n, 8192); lock (sperre) if (spielt && !stoppt && sprungBei != long.MaxValue) { long d = sprungBei - pos; if (d <= 0) { letztBei = umlenken ? letztBei + pos - letztNach : pos; if (!umlenken) { altPos = uhrPos; altHost = uhrHost; } altBis = hoerbar; blende = pos; pos = sprungNach - d; letztNach = pos; umlenken = false; sprungBei = dannBei; sprungNach = dannNach; dannBei = long.MaxValue; continue; } else if (d < m) m = (int)d; } Stueck(aus, m, k, hoerbar); aus = aus[(m * k)..]; n -= m; hoerbar += m / Rate; } if (LtcLink) ReicheDurch(ganz, alle, k, ab); else if (weiter.An) weiter.Nimm(null, 0); }
    void ReicheDurch(Span<float> aus, int n, int k, double t) { int lk = LtcKanal; weiter.Nimm(LtcVon(), Math.Min(t, Zeit.Jetzt)); if (!weiter.An || lk < 0 || lk >= k) return; int akt = int.MinValue; for (int i = 0; i < n; i++) { double s = weiter.Stelle(t + i / Rate); int fr = (int)Math.Floor(s); if (fr != akt) { akt = fr; LTC.Pegel(weiter.Frame(fr), ltcW); } aus[i * k + lk] = ltcW[Math.Clamp((int)((s - fr) * 160), 0, 159)] * LtcPegel; } }
    void Stueck(Span<float> aus, int n, int k, double hoerbar) { lock (sperre) { if (!spielt) return; uhrPos = pos; uhrHost = hoerbar; Array.Clear(l, 0, n); Array.Clear(r, 0, n); for (int i = 0; i < stems.Length; i++) { stems[i].Mische(pos, n, l, r, gain[i], ziel[i]); gain[i] = ziel[i]; }
            // Nach einem Sprung klingt die alte Stelle 5 ms aus, sonst knackt es
            if (blende != long.MinValue) { int m = Math.Min(n, (int)(Rate * .005)); for (int i = 0; i < stems.Length; i++) stems[i].Mische(blende, m, l, r, gain[i], 0); blende = long.MinValue; }
            float z = stoppt ? 0 : Lautstaerke, dg = (z - gesamt) / n; int a = MusikKanal < k ? MusikKanal : -1, b = MusikKanal + 1 < k ? MusikKanal + 1 : -1, lt = LtcAn || LtcLink ? LtcKanal : -1; bool monoA = lt >= 0 && lt == MusikKanal + 1, monoB = lt >= 0 && lt == MusikKanal;
            for (int i = 0; i < n; i++) { float g = gesamt + dg * i, x = l[i] * g, y = r[i] * g; if (monoA) { if (a >= 0) aus[i * k + a] = Math.Clamp((x + y) * 0.5f, -1, 1); } else if (monoB) { if (b >= 0) aus[i * k + b] = Math.Clamp((x + y) * 0.5f, -1, 1); } else { if (a >= 0) aus[i * k + a] = Math.Clamp(x, -1, 1); if (b >= 0) aus[i * k + b] = Math.Clamp(y, -1, 1); } }
            gesamt = z;
            if (LtcAn && !LtcLink && lt >= 0 && lt < k && !stoppt) for (int i = 0; i < n; i++) { double hb = ((pos + i) / Rate + Versatz) * Fps * 160; int fr = (int)Math.Floor(hb / 160); if (fr != ltcFrame) { ltcFrame = fr; LTC.Pegel(fr, Fps, ltc); } aus[i * k + lt] = ltc[Math.Clamp((int)(hb - fr * 160.0), 0, 159)] * LtcPegel; }
            pos += n; if (stoppt) { spielt = stoppt = false; } else if (Laenge > 0 && pos >= Laenge) { spielt = false; gesamt = 0; pos = Laenge; } if (!spielt) uhrHost = 0; } }
}
