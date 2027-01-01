using System.Diagnostics;
using System.Text;
namespace TCMarker;

/// Dateien mit diesen Namen (klein, NFC) in Ordnern und Unterordnern suchen
public static class Suche {
    public static (List<string> Pfade, int Dateien, bool Voll) In(IEnumerable<string> orte, IEnumerable<string> namen) {
        var n = new HashSet<string>(namen); var aus = new List<string>(); int dateien = 0; bool voll = false; var uhr = Stopwatch.StartNew();
        void Nimm(string p) { if (n.Contains(Path.GetFileName(p).Normalize(NormalizationForm.FormC).ToLowerInvariant())) aus.Add(p); }
        var wie = new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true, AttributesToSkip = FileAttributes.Hidden | FileAttributes.System };
        foreach (var o in orte) {
            if (File.Exists(o)) { dateien++; Nimm(o); continue; }
            if (!Directory.Exists(o)) continue;
            foreach (var d in Directory.EnumerateFiles(o, "*", wie)) { if (uhr.Elapsed.TotalSeconds > 60 || aus.Count > 20000) { voll = true; break; } Nimm(d); } }
        return (aus, dateien, voll); }
}
