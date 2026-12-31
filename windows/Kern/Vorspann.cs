namespace TCMarker;

/// AAC-Encoder stellen dem Ton rund 2112 Samples Stille voran. Der Mac schneidet sie weg, Media Foundation nicht.
/// Wie viel es ist, steht in der MP4-Datei: in der Edit List der Tonspur oder im iTunes-Eintrag iTunSMPB.
public static class Vorspann {
    static uint U(byte[] b, int o) => (uint)(b[o] << 24 | b[o + 1] << 16 | b[o + 2] << 8 | b[o + 3]);
    static IEnumerable<(string art, int a, int e)> Kisten(byte[] b, int a, int e) { while (a + 8 <= e) { long n = U(b, a); int k = 8; if (n == 1 && a + 16 <= e) { n = (long)U(b, a + 8) << 32 | U(b, a + 12); k = 16; } if (n == 0) n = e - a; if (n < k || a + n > e) yield break; yield return (System.Text.Encoding.Latin1.GetString(b, a + 4, 4), a + k, (int)(a + n)); a += (int)n; } }
    static (int a, int e)? Kiste(byte[] b, int a, int e, params string[] weg) { foreach (var w in weg) { var k = Kisten(b, a, e).FirstOrDefault(x => x.art == w); if (k.art == null) return null; (a, e) = (k.a, k.e); } return (a, e); }
    static byte[]? Moov(string p) { using var f = File.OpenRead(p); var k = new byte[16]; long o = 0; while (o + 8 <= f.Length) { f.Position = o; if (f.Read(k, 0, 16) < 8) return null; long n = U(k, 0); int kopf = 8; if (n == 1) { n = (long)U(k, 8) << 32 | U(k, 12); kopf = 16; } if (n == 0) n = f.Length - o; if (n < kopf) return null; if (System.Text.Encoding.Latin1.GetString(k, 4, 4) == "moov") { if (n > 200_000_000) return null; var b = new byte[n - kopf]; f.Position = o + kopf; f.ReadExactly(b); return b; } o += n; } return null; }
    public static double Sekunden(string p) { try { if (Path.GetExtension(p).ToLowerInvariant() is not (".m4a" or ".mp4" or ".mov" or ".m4v")) return 0; if (Moov(p) is not { } b) return 0;
            foreach (var t in Kisten(b, 0, b.Length).Where(x => x.art == "trak")) { if (Kiste(b, t.a, t.e, "mdia", "hdlr") is not var (h, _) || U(b, h + 8) != 0x736F756E) continue; if (Kiste(b, t.a, t.e, "mdia", "mdhd") is not var (m, _)) continue; double takt = U(b, m + (b[m] == 1 ? 20 : 12));
                if (Kiste(b, t.a, t.e, "edts", "elst") is var (l, _) && U(b, l + 4) > 0) { long mt = b[l] == 1 ? (long)U(b, l + 16) << 32 | U(b, l + 20) : (int)U(b, l + 12); if (mt > 0 && mt / takt < .2) return mt / takt; if (mt == 0) break; }
                var s = System.Text.Encoding.Latin1.GetString(b); int i = s.IndexOf("iTunSMPB"); if (i > 0) { var z = System.Text.RegularExpressions.Regex.Match(s[i..Math.Min(s.Length, i + 200)], "[0-9A-F]{8} ([0-9A-F]{8}) "); if (z.Success) { double v = Convert.ToInt32(z.Groups[1].Value, 16) / takt; if (v < .2) return v; } } break; } return 0; } catch (Exception) { return 0; } }
}
