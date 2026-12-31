global using static TCMarker.Sprache;
using System.IO.MemoryMappedFiles; using System.Runtime.CompilerServices;
namespace TCMarker;

/// Sprache der Oberfläche, «de» oder «en». Die App setzt sie beim Start.
public static class Sprache {
    public static string Jetzt = "de";
    public static string _t(string de, string en) => Jetzt == "en" ? en : de;
}

public static class Ordner {
    static string An(string p) { Directory.CreateDirectory(p); return p; }
    public static readonly string Basis = Umzug(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "TC Marker"));
    /// Bis 1.9 hieß die App Cue Marker: letzten Stand mitnehmen
    static string Umzug(string p) { An(p); try { var hier = Path.Combine(p, "aktuell.json"); if (File.Exists(hier) || Environment.GetCommandLineArgs().Any(x => x is "--test" or "--selbsttest")) return p; var alt = Path.Combine(p, "..", "Cue Marker", "aktuell.json"); if (File.Exists(alt)) File.Copy(alt, hier); } catch { } return p; }
    public static readonly string Cache = An(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "TC Marker", "Cache"));
    /// Dateiname im Cache, der sich ändert, sobald die Quelldatei sich ändert
    public static string Schluessel(string pfad, string zusatz) { var i = new FileInfo(pfad); ulong h = 14695981039346656037; foreach (var c in System.Text.Encoding.UTF8.GetBytes($"4|{pfad}|{i.Length}|{i.LastWriteTimeUtc.Ticks}|{zusatz}")) h = (h ^ c) * 1099511628211; return h.ToString("x"); }
}
public enum Art { I16, I24, I32, F32 }

/// Eine Tonspur. WAV wird direkt von der Platte gelesen, alles andere einmal in den Cache gewandelt.
public sealed unsafe class Stem {
    public readonly string Pfad; public double Rate = 44100; public int Kanaele = 2; public Art Art; public long Frames; public int Schritt = 4;
    /// Lage auf der Zeitachse vom Song, in Frames: Null ist die Stelle vom Dateianfang, hörbar ist [An, Aus)
    public long Null, An, Aus; bool geschnitten;
    /// Sekunden: `ab` Dateianfang auf der Zeitachse (auch negativ), `von` und `bis` Schnitt in Dateizeit, `bis` kleiner 0 heißt bis zum Ende
    public void Lege(double ab, double von, double bis) { long v = Math.Clamp((long)Math.Round(von * Rate, MidpointRounding.AwayFromZero), 0, Frames), b = bis < 0 ? Frames : Math.Clamp((long)Math.Round(bis * Rate, MidpointRounding.AwayFromZero), v, Frames); Null = (long)Math.Round(ab * Rate, MidpointRounding.AwayFromZero); An = Math.Max(0, Null + v); Aus = Math.Max(An, Null + b); geschnitten = v > 0 || b < Frames || Null < 0; }
    byte* daten; MemoryMappedFile? karte; MemoryMappedViewAccessor? sicht;
    /// (Quelle, Ziel, Samplerate oder null): schreibt eine WAV-Datei mit 16 Bit. Kommt von der Plattform.
    public static Action<string, string, double?> Wandler = (_, _, _) => throw new Fehler(_t("Format nicht unterstützt", "Format not supported"));

    public Stem(string pfad) { Pfad = pfad; if (!File.Exists(pfad)) throw new Fehler(_t("Datei fehlt: ", "File missing: ") + Path.GetFileName(pfad)); if (!OeffneWav(pfad) && !OeffneWav(Wandle(pfad, null))) throw new Fehler(Path.GetFileName(pfad) + _t(" hat keinen lesbaren Ton", " has no readable audio")); }
    Stem(string cache, string original) { Pfad = original; if (!OeffneWav(cache)) throw new Fehler(_t("Cache unlesbar", "Cache unreadable")); }
    // Absichtlich nur über den Finalizer: Mischer und Vorlader lesen über rohe Zeiger, solange noch jemand den Stem kennt.
    ~Stem() { if (sicht != null) { sicht.SafeMemoryMappedViewHandle.ReleasePointer(); sicht.Dispose(); karte!.Dispose(); sicht = null; } }
    public Stem InRate(double r) => r == Rate ? this : new Stem(Wandle(Pfad, r), Pfad);
    static string Wandle(string p, double? r) { var ziel = Path.Combine(Ordner.Cache, Ordner.Schluessel(p, "" + (r ?? 0)) + ".wav"); if (File.Exists(ziel)) return ziel; var tmp = ziel + "." + Guid.NewGuid().ToString("N")[..8] + ".teil"; try { Wandler(p, tmp, r); File.Move(tmp, ziel, true); } finally { if (File.Exists(tmp)) File.Delete(tmp); } return ziel; }

    bool OeffneWav(string p) {
        FileStream fs; try { fs = new FileStream(p, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete); } catch (Exception) { throw new Fehler($"{_t("Kann", "Cannot open")} {Path.GetFileName(p)}{_t(" nicht öffnen", "")}"); }
        long n = fs.Length; if (n <= 44) { fs.Dispose(); return false; }
        var k = MemoryMappedFile.CreateFromFile(fs, null, 0, MemoryMappedFileAccess.Read, HandleInheritability.None, false); var v = k.CreateViewAccessor(0, 0, MemoryMappedFileAccess.Read); byte* b = null; v.SafeMemoryMappedViewHandle.AcquirePointer(ref b);
        uint U32(long o) => Unsafe.ReadUnaligned<uint>(b + o); int U16(long o) => Unsafe.ReadUnaligned<ushort>(b + o);
        bool ok = false;
        if ((U32(0) == 0x46464952 || U32(0) == 0x34364652) && U32(8) == 0x45564157) { long o = 12; bool fmt = false;
            while (o + 8 <= n) { uint id = U32(o); long len = U32(o + 4), start = o + 8;
                if (id == 0x20746d66 && start + 16 <= n) { int tag = U16(start), bits = U16(start + 14); Kanaele = U16(start + 2); Rate = U32(start + 4); if (tag == 0xFFFE && len >= 26) tag = U16(start + 24);
                    Art? a = (tag, bits) switch { (1, 16) => Art.I16, (1, 24) => Art.I24, (1, 32) => Art.I32, (3, 32) => Art.F32, _ => null }; if (a == null) break; Art = a.Value; Schritt = Kanaele * bits / 8; fmt = Kanaele > 0 && Rate is >= 4000 and <= 768000; }
                else if (id == 0x61746164 && fmt) { if (len == 0xFFFFFFFF || start + len > n) len = n - start; daten = b + start; Frames = len / Schritt; ok = Frames > 0; break; }
                o = start + len + (len & 1); } }
        if (!ok) { v.SafeMemoryMappedViewHandle.ReleasePointer(); v.Dispose(); k.Dispose(); return false; }
        karte = k; sicht = v; Null = An = 0; Aus = Frames; geschnitten = false; return true; }

    [MethodImpl(MethodImplOptions.AggressiveInlining)] public float Wert(long frame, int k) { byte* p = daten + frame * Schritt;
        switch (Art) { case Art.I16: return Unsafe.ReadUnaligned<short>(p + k * 2) * (1f / 32768);
            case Art.I24: { byte* q = p + k * 3; return (q[0] << 8 | q[1] << 16 | (sbyte)q[2] << 24) * (1f / 2147483648); }
            case Art.I32: return Unsafe.ReadUnaligned<int>(p + k * 4) * (1f / 2147483648); default: return Unsafe.ReadUnaligned<float>(p + k * 4); } }
    /// Mischt in Echtzeit in zwei Puffer, mit Rampe von g0 nach g1.
    public void Mische(long ab, int anzahl, float[] l, float[] r, float g0, float g1) { if (g0 == 0 && g1 == 0) return; int a = (int)Math.Clamp(An - ab, 0, anzahl), e = (int)Math.Clamp(Aus - ab, 0, anzahl); if (a >= e) return; long o = ab - Null;
        float dg = (g1 - g0) / anzahl; int k2 = Kanaele > 1 ? 1 : 0;
        // Am Schnitt 3 ms weich, sonst knackt es
        if (geschnitten && (ab + a < An + 128 || ab + e > Aus - 128)) for (int i = a; i < e; i++) { float g = (g0 + dg * i) * Math.Min(128, Math.Min(ab + i - An, Aus - 1 - ab - i)) / 128f; l[i] += Wert(o + i, 0) * g; r[i] += Wert(o + i, k2) * g; }
        else for (int i = a; i < e; i++) { float g = g0 + dg * i; l[i] += Wert(o + i, 0) * g; r[i] += Wert(o + i, k2) * g; } GC.KeepAlive(this); }
    /// Mono in Songzeit ab max(0, von). Vor dem Track ist Stille, nach seinem Ende hört das Feld auf.
    public float[] Mono(long von, long bis) { long s = Math.Max(0, von), n = Null, e = Math.Min(Aus, bis), a = Math.Max(s, An); if (e <= a) return []; var x = new float[e - s]; int k2 = Kanaele > 1 ? 1 : 0; for (long i = a; i < e; i++) x[i - s] = (Wert(i - n, 0) + Wert(i - n, k2)) * 0.5f; GC.KeepAlive(this); return x; }
    /// Mono in Dateizeit, ohne Lage und Schnitt
    public float[] Roh() { var x = new float[Frames]; int k2 = Kanaele > 1 ? 1 : 0; for (int i = 0; i < x.Length; i++) x[i] = (Wert(i, 0) + Wert(i, k2)) * 0.5f; GC.KeepAlive(this); return x; }
    /// Spitzenwerte, 200 pro Sekunde, als Bytes.
    public byte[] Spitzen(double proSek = 200) { int n = (int)(Frames / Rate * proSek) + 1, k2 = Kanaele > 1 ? 1 : 0; var aus = new byte[n];
        for (int i = 0; i < n; i++) { long a = (long)(i / proSek * Rate), e = Math.Min(Frames, (long)((i + 1) / proSek * Rate)); float m = 0; for (long j = a; j < e; j += 2) m = Math.Max(m, Math.Max(Math.Abs(Wert(j, 0)), Math.Abs(Wert(j, k2)))); aus[i] = (byte)Math.Min(255, m * 255); } GC.KeepAlive(this); return aus; }
    static int summe;
    /// Seiten vorladen, damit der Audio-Thread nie auf die Platte wartet.
    public void Vorladen(long ab, long anzahl) { long a = Math.Max(0, ab - Null) * Schritt, e = Math.Min(Frames, ab - Null + anzahl) * Schritt; if (e <= a) return; int s = 0; for (long o = a; o < e; o += 4096) s += daten[o]; s += daten[e - 1]; Volatile.Write(ref summe, s); GC.KeepAlive(this); }

    /// Mono-Mischung aus Spuren zwischen zwei Songzeiten
    public static (float[] x, double fs)? Mischung(IReadOnlyList<Stem?> st, int[] q, double von, double bis) { var s = q.Where(i => i >= 0 && i < st.Count && st[i] != null).Select(i => st[i]!).ToArray(); if (s.Length == 0) return null; double f = s[0].Rate; long a = (long)(Math.Max(0, von) * f), e = (long)(Math.Min(bis, 36000) * f); float[] x = [];
        foreach (var t in s) { var m = t.Mono(a, e); if (m.Length > x.Length) Array.Resize(ref x, m.Length); for (int i = 0; i < m.Length; i++) x[i] += m[i]; } return x.Length == 0 ? null : (x, f); }
}

public static class Songs {
    public static readonly HashSet<string> Ton = [".wav", ".aif", ".aiff", ".aifc", ".mp3", ".m4a", ".aac", ".flac", ".wma", ".ogg"], Video = [".mp4", ".mov", ".m4v", ".mkv", ".webm", ".avi", ".wmv"];
    static bool IstTon(string p) => Ton.Contains(Path.GetExtension(p).ToLowerInvariant()) && !Path.GetFileName(p).StartsWith("._");
    /// Sortiert wie im Dateimanager: Zahlen nach Wert, sonst ohne Groß und Klein
    public static int Natuerlich(string a, string b) { int i = 0, j = 0; while (i < a.Length && j < b.Length) { if (char.IsAsciiDigit(a[i]) && char.IsAsciiDigit(b[j])) { int i0 = i, j0 = j; while (i < a.Length && char.IsAsciiDigit(a[i])) i++; while (j < b.Length && char.IsAsciiDigit(b[j])) j++; var x = a[i0..i].TrimStart('0'); var y = b[j0..j].TrimStart('0'); int c = x.Length != y.Length ? x.Length - y.Length : string.CompareOrdinal(x, y); if (c != 0) return c; }
            else { int c = string.Compare(a, i, b, j, 1, StringComparison.CurrentCultureIgnoreCase); if (c != 0) return c; i++; j++; } } return (a.Length - i) - (b.Length - j); }
    /// Ordner mit Audiodateien = ein Song mit Stems. Einzelne Dateien = je ein Song.
    public static List<object> Aus(IEnumerable<string> pfade) { var aus = new List<object>(); Comparison<string> v = (a, b) => Natuerlich(Path.GetFileName(a), Path.GetFileName(b));
        void O(string u, int tiefe) { string[] d, o; try { d = Directory.GetFiles(u); o = Directory.GetDirectories(u); } catch (Exception) { return; }
            static bool Sichtbar(string p) => !Path.GetFileName(p).StartsWith('.') && (File.GetAttributes(p) & FileAttributes.Hidden) == 0;
            var t = d.Where(p => IstTon(p) && Sichtbar(p)).ToList(); t.Sort(v); if (t.Count > 0) aus.Add(new { name = Path.GetFileName(u.TrimEnd('\\', '/')), pfade = t.Select(J).ToArray() }); if (tiefe < 4) { var l = o.Where(Sichtbar).ToList(); l.Sort(v); foreach (var x in l) O(x, tiefe + 1); } }
        foreach (var u in pfade) if (Directory.Exists(u)) O(u, 0); else if (IstTon(u)) aus.Add(new { name = Path.GetFileNameWithoutExtension(u), pfade = new[] { J(u) } }); return aus; }
    /// Die Oberfläche kennt nur Schrägstriche wie auf dem Mac
    static string J(string p) => Path.DirectorySeparatorChar == '\\' ? p.Replace('\\', '/') : p;
}
