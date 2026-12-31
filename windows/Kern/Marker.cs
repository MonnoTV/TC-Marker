namespace TCMarker;

/// Marker, die schon in den Dateien eines Songs stecken: Cue-Punkte in WAV-Dateien und Reaper-Projekte daneben.
public static class MarkerLeser {
    /// Cue-Punkte einer WAV-Datei. Liest nur die Köpfe der Blöcke, nicht den Ton.
    public static (List<(double t, string n)> punkte, double dauer) Wav(string pfad) { var leer = new List<(double, string)>();
        try { using var f = new FileStream(pfad, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete); long ende = f.Length;
            byte[] Lies(long ab, int n) { f.Position = ab; var b = new byte[(int)Math.Max(0, Math.Min(n, ende - ab))]; f.ReadExactly(b); return b; }
            static long U32(byte[] d, int o) => o + 4 <= d.Length ? BitConverter.ToUInt32(d, o) : 0; static string Id(byte[] d, int o) => o + 4 <= d.Length ? System.Text.Encoding.ASCII.GetString(d, o, 4) : "";
            var kopf = Lies(0, 12); if (Id(kopf, 0) is not ("RIFF" or "RF64") || Id(kopf, 8) != "WAVE") return (leer, 0);
            long o = 12, rate = 0, ton64 = 0, proSek = 0, ton = 0; var punkte = new List<(long id, long pos)>(); var namen = new Dictionary<long, string>();
            while (o + 8 <= ende) { var k = Lies(o, 8); var art = Id(k, 0); long len = U32(k, 4); if (k.AsSpan(0, 4).ContainsAnyExceptInRange((byte)32, (byte)126) || art == "data" && len == 0) break;
                if (art == "ds64") { var d = Lies(o + 8, 16); ton64 = U32(d, 8) | U32(d, 12) << 32; }
                if (art == "data" && len == 0xFFFFFFFF) { if (ton64 <= 0 || ton64 > ende) break; len = ton64; }
                if (art == "data") ton = Math.Min(len, ende - o - 8);
                if (len <= 4_000_000 && art is ("fmt " or "cue " or "LIST")) { var d = Lies(o + 8, (int)len);
                    if (art == "fmt ") { rate = U32(d, 4); proSek = U32(d, 8); }
                    else if (art == "cue ") { long n = Math.Min(U32(d, 0), Math.Max(0, d.Length - 4) / 24); for (int i = 0; i < n; i++) punkte.Add((U32(d, 4 + i * 24), U32(d, 24 + i * 24))); }
                    else if (Id(d, 0) == "adtl") { long q = 4; while (q + 8 <= d.Length) { long n = U32(d, (int)q + 4); if (Id(d, (int)q) == "labl" && n > 4 && q + 8 + n <= d.Length) { var t = d.AsSpan((int)q + 12, (int)n - 4); int z = t.IndexOf((byte)0); namen[U32(d, (int)q + 8)] = Text(z < 0 ? t : t[..z]); } q += 8 + n + (n & 1); } } }
                o += 8 + len + (len & 1); }
            return (rate > 0 ? punkte.Select(p => ((double)p.pos / rate, namen.GetValueOrDefault(p.id, ""))).ToList() : leer, proSek > 0 ? (double)ton / proSek : 0); } catch (Exception) { return (leer, 0); } }
    static string Text(ReadOnlySpan<byte> b) { try { return new System.Text.UTF8Encoding(false, true).GetString(b); } catch (ArgumentException) { return System.Text.Encoding.Latin1.GetString(b); } }

    /// Alle Stems eines Songs: gleiche Punkte nur einmal, dazu die Reaper-Projekte im selben Ordner und eins darüber, neueste zuerst.
    public static object Alle(string[] pfade) { var aus = new List<(double t, string n)>(); double dauer = 0;
        foreach (var p in pfade.Where(p => Path.GetExtension(p).ToLowerInvariant() is ".wav" or ".wave")) { var w = Wav(p); dauer = Math.Max(dauer, w.dauer); foreach (var m in w.punkte) { if (aus.Any(x => Math.Abs(x.t - m.t) < .01 && (x.n == m.n || m.n == ""))) continue; aus.RemoveAll(x => Math.Abs(x.t - m.t) < .01 && x.n == ""); aus.Add(m); } }
        var rpp = new List<string>(); var o = pfade.Length > 0 ? Path.GetDirectoryName(pfade[0]) : null;
        foreach (var (d, max) in new[] { (o, 10), (o == null ? null : Path.GetDirectoryName(o), 20) }) if (d != null) try { rpp.AddRange(Directory.GetFiles(d).Where(x => x.EndsWith(".rpp", StringComparison.OrdinalIgnoreCase) && !Path.GetFileName(x).StartsWith('.')).OrderByDescending(File.GetLastWriteTimeUtc).Take(max)); } catch (Exception) { }
        return new { wav = aus.OrderBy(x => x.t).Select(x => new object[] { x.t, x.n }).ToArray(), rpp = rpp.Select(Schraeg).ToArray(), dauer, eigene = Schraeg(o ?? "") }; }
    static string Schraeg(string p) => Path.DirectorySeparatorChar == '\\' ? p.Replace('\\', '/') : p;
}
