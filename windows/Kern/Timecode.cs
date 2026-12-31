using System.Numerics;
namespace TCMarker;

/// Gemeinsame Zeitachse in Sekunden (unter Windows QPC, wie WASAPI).
public static class Zeit { public static double Jetzt => System.Diagnostics.Stopwatch.GetTimestamp() / (double)System.Diagnostics.Stopwatch.Frequency; }

public readonly record struct TC(int H, int M, int S, int F, int Fps, bool Df) {
    public bool Gueltig => H < 24 && M < 60 && S < 60 && F < Fps;
    public TC Plus(int n) { int min = H * 60 + M, x = (min * 60 + S) * Fps + F; if (Df) x -= 2 * (min - min / 10); x += n; int tag = Df ? 2589408 : 86400 * Fps; x = (x % tag + tag) % tag; if (Df) { int d = x / 17982, r = x % 17982; x += 18 * d + (r > 1 ? 2 * ((r - 2) / 1798) : 0); } return new TC(x / Fps / 3600, x / Fps / 60 % 60, x / Fps % 60, x % Fps, Fps, Df); }
    /// Fortlaufende Nummer im Tag, `Plus` auf 00:00:00:00 ist die Umkehrung
    public int Nummer { get { int min = H * 60 + M; return (min * 60 + S) * Fps + F - (Df ? 2 * (min - min / 10) : 0); } }
    /// Sekunden seit Mitternacht, `x` Frames weiter, mit Bruchteil. Für Live, wo ganze Frames zu grob sind
    /// Drop Frame läuft mit der echten Zeit, die ausgelassenen Nummern dürfen darum keinen Sprung machen
    public double Sekunden(double x) { if (Df) return (Nummer + x) * 1001 / 30000; double g = Math.Floor(x); var t = Plus((int)g); return t.H * 3600 + t.M * 60 + t.S + (t.F + x - g) / Fps; }
    public bool Gleich(TC t) => H == t.H && M == t.M && S == t.S && F == t.F;
    public string Text => $"{H:00}:{M:00}:{S:00}{(Df ? ';' : ':')}{F:00}";
    public static string RateName(double r, bool df) { double b = new[] { 23.976, 24, 25, 29.97, 30 }.MinBy(a => Math.Abs(a - r)); return (b == 23.976 ? "23,98" : b == 29.97 ? "29,97" : ((int)b).ToString()) + (df ? " df" : ""); }
}

/// Macht aus dem gelesenen LTC wieder ein sauberes Signal. Läuft frei mit dem Tempo vom Eingang und zieht nur sanft nach, darum zittert nichts. Wie in Eingang.swift.
/// `Wann`: Moment, an dem das Frame zu Ende war. `Bis`: so lange gilt es ohne neues Signal
public readonly record struct LtcQuelle(TC Tc, double Wann, double Rate, double Bis);
public struct Weitergabe() { public bool An { get; private set; } TC tc; double n0, t0, rate = 30, letzte = -1;
    public void Nimm(LtcQuelle? quelle, double jetzt) { if (quelle is not { } q || jetzt >= q.Bis || q.Rate <= 20) { An = false; letzte = -1; return; } if (q.Wann == letzte) return; letzte = q.Wann; double soll = q.Tc.Nummer + 1, ist = n0 + (q.Wann - t0) * rate, ab = soll - ist;
        n0 = !An || Math.Abs(ab) > .5 || tc.Fps != q.Tc.Fps || tc.Df != q.Tc.Df ? soll : ist + ab * .1; t0 = q.Wann; rate = q.Rate; tc = q.Tc; An = true; }
    public readonly double Stelle(double t) => n0 + (t - t0) * rate;
    public readonly TC Frame(int n) => new TC(0, 0, 0, 0, tc.Fps, tc.Df).Plus(n); }

/// Windows meldet Eingangspuffer mal früher, mal später. Gezählte Samples geben den Takt vor, die Uhr zieht nur langsam nach.
public struct Taktglaetter() { double basis; long n; int weit;
    /// Zeitpunkt des ersten der `neu` Samples, die gerade angekommen sind
    public double Zeit(int neu, double rate, double jetzt) { double h = jetzt - (n + neu) / rate; weit = Math.Abs(h - basis) > .06 ? weit + 1 : 0; if (n == 0 || weit > 5) { basis = h; weit = 0; } else basis += (h - basis) * (n < rate ? .05 : .004); double t = basis + n / rate; n += neu; return t; } }

public static class LTC {
    public static void Pegel(TC t, float[] p) => Pegel(((t.H * 60 + t.M) * 60 + t.S) * t.Fps + t.F, t.Fps, p, t.Df);
    /// Ein Frame als 160 halbe Bits mit +1 und -1. Jedes Frame hat gerade viele Einsen und startet darum immer gleich.
    public static void Pegel(int f, int fps, float[] p, bool df = false) { int tag = 86400 * fps, n = (f % tag + tag) % tag, ff = n % fps, s = n / fps % 60, m = n / fps / 60 % 60, h = n / fps / 3600;
        ulong a = (ulong)(ff % 10) | (ulong)(ff / 10) << 8 | (ulong)(s % 10) << 16 | (ulong)(s / 10) << 24 | (ulong)(m % 10) << 32 | (ulong)(m / 10) << 40 | (ulong)(h % 10) << 48 | (ulong)(h / 10) << 56; if (df) a |= 1UL << 10; const ulong sync = 0xBFFC; if (((BitOperations.PopCount(a) + BitOperations.PopCount(sync)) & 1) == 1) a |= 1UL << (fps == 25 ? 59 : 27);
        float w = 1; for (int i = 0; i < 80; i++) { w = -w; p[i * 2] = w; if (((i < 64 ? a >> i : sync >> (i - 64)) & 1) == 1) w = -w; p[i * 2 + 1] = w; } }
}

/// Liest LTC aus einem Kanal. Läuft im Audio-Thread, legt keinen Speicher an.
public sealed class LtcLeser(double rate) { bool hoch, halb; double seit, bit = rate / 2160, zaehler, letzter = -1, dauer; float spitze; ulong daten; ushort sync; int anz; TC vorher; public float Pegel; public TC Tc; public double Fps;
    public bool Nimm(float x) { zaehler++; seit++; spitze = Math.Max(Math.Abs(x), spitze * 0.9995f); float grenze = Math.Max(0.003f, spitze * 0.25f); bool neu = false; Pegel = spitze;
        if (hoch ? x < -grenze : x > grenze) { hoch = !hoch; double d = seit; seit = 0; if (d > bit * 3) { halb = false; sync = 0; } else if (d < bit * 0.75) { if (halb) { halb = false; neu = Schiebe(true); } else halb = true; bit += (d * 2 - bit) * 0.01; } else { if (halb) { halb = false; sync = 0; } neu = Schiebe(false); bit += (d - bit) * 0.02; } bit = Math.Min(rate / 1500, Math.Max(rate / 3000, bit)); } return neu; }
    bool Schiebe(bool b) { daten = daten >> 1 | (ulong)(sync & 1) << 63; sync = (ushort)(sync >> 1 | (b ? 0x8000 : 0)); if (sync != 0xBFFC) return false; int W(int a, int n) => (int)(daten >> a) & ((1 << n) - 1); int e0 = W(0, 4), e1 = W(16, 4), e2 = W(32, 4), e3 = W(48, 4); if (e0 > 9 || e1 > 9 || e2 > 9 || e3 > 9) return false;
        double d = zaehler - letzter; if (letzter > 0 && d < rate / 20 && d > rate / 35) { if (anz < 60) anz++; dauer += (d - dauer) / anz; } else { anz = 0; dauer = 0; } letzter = zaehler; double r = dauer > 0 ? rate / dauer : rate / (bit * 80); Fps = r;
        var t = new TC(e3 + 10 * W(56, 2), e2 + 10 * W(40, 3), e1 + 10 * W(24, 3), e0 + 10 * W(8, 2), r < 24.5 ? 24 : r < 27 ? 25 : 30, W(10, 1) == 1 && r > 27); var q = t with { Fps = Math.Max(t.Fps, t.F + 1) };
        bool folgt = vorher.Fps > 0 && vorher.Plus(1).Gleich(t) || vorher.F >= 23 && t.F <= 2 && vorher.S != t.S; vorher = t; if (!q.Gueltig || !folgt) return false; Tc = t; return true; } }

/// Sucht LTC auf allen Kanälen eines Eingangs. Die Plattform ruft `Lies` mit verschachtelten Samples auf.
public sealed class LtcSucher { readonly object sperre = new(); LtcLeser[] leser = []; double rate = 48000, wann; int gefunden = -1; TC tc; double fps, nach; float pegel; public string Uid = "", Fehler = ""; public int Kanaele => leser.Length;
    public void Neu(int kanaele, double r) { lock (sperre) { rate = r; leser = Enumerable.Range(0, Math.Min(64, kanaele)).Select(_ => new LtcLeser(r)).ToArray(); pegel = 0; } }
    /// Anderer Eingang gewählt. Kommt nur dasselbe Gerät zurück, bleibt die Uhr stehen
    public void Vergiss() { lock (sperre) { gefunden = -1; pegel = 0; } }
    /// `t0`: Zeitpunkt des ersten Samples
    public void Lies(ReadOnlySpan<float> x, int kan, double t0) { lock (sperre) { float laut = 0; int m = x.Length / kan; for (int j = 0; j < Math.Min(kan, leser.Length); j++) { var q = leser[j]; for (int i = 0; i < m; i++) if (q.Nimm(x[i * kan + j]) && (gefunden < 0 || gefunden == j || t0 - wann > 0.5)) { gefunden = j; tc = q.Tc; fps = q.Fps; nach = Nachlauf.Sek; wann = t0 + i / rate; } laut = Math.Max(laut, q.Pegel); } pegel = laut; } }
    public (int kanal, TC tc, double fps, double wann) Roh() { lock (sperre) return (gefunden, tc, fps, wann); }
    /// Für «Link auf LTC raus»
    public LtcQuelle? Quelle() { lock (sperre) return gefunden < 0 ? null : new LtcQuelle(tc, wann, fps, wann + Math.Max(.25, nach)); }
    public object Stand() { lock (sperre) { double alter = Zeit.Jetzt - wann; bool g = gefunden >= 0, da = g && alter < 0.25; var (rollt, rest) = Nachlauf.Lage(alter, g ? nach : 0, da); double x = 1 + Math.Max(0, da || rollt ? Math.Min(alter, Math.Max(nach, 0.1)) : nach) * fps; return new { sek = g ? tc.Sekunden(x) : 0, uid = Uid, fehler = Fehler, kanaele = Kanaele, kanal = gefunden + 1, da, gesehen = g, rollt, rest, tc = g ? tc.Plus((int)x).Text : "", fps = g ? TC.RateName(fps, tc.Df) : "", pegel = pegel > 0.004 ? 20 * Math.Log10(pegel) : -120 }; } } }

/// Erzeugt MTC. `Takt` sagt, wann die nächste Nachricht fällig ist.
public sealed class MtcGeber { int naechstes; public volatile bool Laeuft, An; public int Fps = 30; public double Versatz; public Func<(double zeit, double host)?> Uhr = () => null; public Action<byte[]> Sende = _ => { };
    int Kennung => Fps == 24 ? 0 : Fps == 25 ? 1 : 3;
    static (int h, int m, int s, int f) Teile(int f, int fps) { int t = 86400 * fps, n = (f % t + t) % t; return (n / fps / 3600, n / fps / 60 % 60, n / fps % 60, n % fps); }
    public static byte Viertel(int k, int h, int m, int s, int f, int art) { int v = k switch { 0 => f & 15, 1 => f >> 4, 2 => s & 15, 3 => s >> 4, 4 => m & 15, 5 => m >> 4, 6 => h & 15, _ => h >> 4 | art << 1 }; return (byte)(k << 4 | v & 15); }
    /// Sendet alles Fällige und gibt die Sekunden bis zur nächsten Nachricht zurück.
    public double Takt() { if (!An || Uhr() is not var (zeit, host)) { Laeuft = false; return 0.008; } int fps = Fps; double qps = fps * 4, q = (zeit + Versatz + Zeit.Jetzt - host) * qps;
        if (!Laeuft || Math.Abs(naechstes - q) > qps * 0.12) { Laeuft = true; naechstes = (int)Math.Ceiling(q / 8) * 8; var t = Teile(naechstes / 4, fps); Sende([0xF0, 0x7F, 0x7F, 0x01, 0x01, (byte)(Kennung << 5 | t.h), (byte)t.m, (byte)t.s, (byte)t.f, 0xF7]); }
        while (naechstes <= q) { int k = (naechstes % 8 + 8) % 8; var t = Teile((naechstes - k) / 4, fps); Sende([0xF1, Viertel(k, t.h, t.m, t.s, t.f, Kennung)]); naechstes++; } return (naechstes - q) / qps; } }

/// Liest MTC aus einem MIDI-Eingang.
/// After Roll: Reißt der Timecode ab, läuft die Uhr so lange weiter und bleibt dann stehen. Jede Quelle merkt sich den Wert, der beim letzten Signal galt.
public static class Nachlauf { static double s; public static double Sek { get => Volatile.Read(ref s); set => Volatile.Write(ref s, value); } public static (bool rollt, double rest) Lage(double alter, double nach, bool da) => !da && alter < nach ? (true, nach - alter) : (false, 0); }

public sealed class MtcLeser(string name) { public readonly string Name = name; readonly object sperre = new(); readonly int[] teile = new int[8]; int folge, anz; TC tc; double fps, wann, qf, abstand, t0, nach, gut; bool gesehen, steht = true;
    static (int, bool) Art(int k) => k == 0 ? (24, false) : k == 1 ? (25, false) : (30, k == 2);
    public void Ganz(byte[] b, double t) { if (b.Length < 10 || b[0] != 0xF0 || b[1] != 0x7F || b[3] != 1 || b[4] != 1) return; var (f, df) = Art(b[5] >> 5 & 3); var x = new TC(b[5] & 31, b[6], b[7], b[8], f, df); if (!x.Gueltig) return; lock (sperre) { tc = x; wann = t; gesehen = true; steht = true; folge = 0; if (fps == 0) fps = df ? 29.97 : f; } }
    public void Viertel(byte b, double t) { lock (sperre) { int k = b >> 4 & 7; double d = t - qf; qf = t; /* WinMM stempelt nur auf die Millisekunde und manchmal im Schwung: über viele Nachrichten messen statt einzeln */ if (d > 0.1) { anz = 0; abstand = 0; } if (anz == 0) t0 = t; else if (anz >= 24) abstand = (t - t0) / anz; anz++; if (anz > 480) { anz = 240; t0 = t - 240 * abstand; } folge = k == 0 ? 1 : folge == k ? k + 1 : 0; teile[k] = b & 15; if (folge > 0 && t - gut < 0.1) { gut = t; nach = Nachlauf.Sek; } // Erst ein ganzer Satz gilt als Signal, danach jedes Stück, das dazu passt
            if (folge != 8) return; folge = 0; var v = teile; var (f, df) = Art(v[7] >> 1 & 3); var x = new TC(v[6] | (v[7] & 1) << 4, v[4] | v[5] << 4, v[2] | v[3] << 4, v[0] | v[1] << 4, f, df); if (!x.Gueltig) return; tc = x.Plus(1); wann = t - 0.75 / f; gut = t; nach = Nachlauf.Sek; gesehen = true; steht = false; if (abstand > 0) fps = 0.25 / abstand; } }
    public object? Stand() { lock (sperre) { if (!gesehen) return null; double jetzt = Zeit.Jetzt, r = fps > 0 ? fps : tc.Fps; bool da = !steht && jetzt - gut < 0.25; var (rollt, rest) = Nachlauf.Lage(jetzt - gut, steht ? 0 : nach, da); double z = da || rollt ? Math.Min(jetzt, gut + Math.Max(nach, 0.05)) - wann : !steht && nach > 0 ? gut + nach - wann : 0; return new { name = Name, da, rollt, rest, tc = tc.Plus(Math.Max(0, (int)(z * r))).Text, sek = tc.Sekunden(Math.Max(0, z * r)), fps = TC.RateName(tc.Df ? 29.97 : anz > 100 ? r : tc.Fps, tc.Df) }; } } }
