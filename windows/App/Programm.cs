using System.IO.Pipes; using TCMarker;

static class Programm { [STAThread] static void Main(string[] args) {
        Stem.Wandler = Medien.Wandle; if (args.Contains("--selbsttest")) { var l = new List<string>(); int f = Selbsttest.Lauf(l.Add) + WinTest.Lauf(l.Add, args); File.WriteAllLines(args[^1], l); Environment.Exit(f); }
        if (args.Length == 3 && args[0] == "--einspielen") { Einspielen(args[1], int.Parse(args[2])); return; }
        if (args.Length == 2 && args[0] == "--kopieren") { Kopieren(args[1]); return; }
        bool test = args.Contains("--test"); using var m = new Mutex(true, "TC Marker MonnoTV", out bool erste); if (!erste && !test) { try { using var p = new NamedPipeClientStream(".", "TC Marker MonnoTV", PipeDirection.Out); p.Connect(2000); using var w = new StreamWriter(p); w.Write(string.Join("\n", args.Select(Path.GetFullPath))); } catch (Exception) { } return; }
        SpracheLesen(args, test);
        try { var rest = Path.Combine(Path.GetTempPath(), "TCMarkerUpdate"); if (!test && Directory.Exists(rest)) Directory.Delete(rest, true); } catch (Exception) { }
        ApplicationConfiguration.Initialize(); Application.SetColorMode(SystemColorMode.Dark); Application.Run(new Fenster(args, test)); GC.KeepAlive(m); }

    /// Läuft aus dem entpackten Update: wartet, bis die alte App zu ist, legt die neuen Dateien darüber und startet sie
    static void Einspielen(string ziel, int pid) {
        SpracheLesen([], false);
        // Die Sperre der App halten: Wer während des Einspielens doppelklickt, startet nichts Halbes
        using var sperre = new Mutex(false, "TC Marker MonnoTV"); bool meine = false;
        using var fenster = new Form { Text = "TC Marker", Size = new Size(420, 130), StartPosition = FormStartPosition.CenterScreen, FormBorderStyle = FormBorderStyle.FixedDialog, ControlBox = false };
        fenster.Controls.Add(new Label { Text = Sprache._t("Update wird installiert …", "Installing update …"), Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter }); fenster.Show(); Application.DoEvents();
        try { try { using var alt = System.Diagnostics.Process.GetProcessById(pid); alt.WaitForExit(60000); } catch (ArgumentException) { }
            try { meine = sperre.WaitOne(10000); } catch (AbandonedMutexException) { meine = true; }
            if (!meine) throw new InvalidOperationException(Sprache._t("TC Marker läuft noch.", "TC Marker is still running."));
            if (!new[] { "TC Marker.exe", "bruecke.js", Path.Combine("ui", "index.html") }.All(f => File.Exists(Path.Combine(AppContext.BaseDirectory, f)))) throw new InvalidOperationException(Sprache._t("Das Update ist unvollständig.", "The update is incomplete."));
            // Auch wenn neue Dateien gehen, können die vorhandenen geschützt sein
            if (!Updater.Schreibbar(ziel)) MitErlaubnis(ziel); else try { Updater.Ersetze(AppContext.BaseDirectory, ziel); } catch (UnauthorizedAccessException) { MitErlaubnis(ziel); } }
        catch (Exception x) { MessageBox.Show(Sprache._t("Das Update ließ sich nicht einspielen, die alte Version bleibt.", "The update could not be installed, the old version stays.") + "\n\n" + x.Message, "TC Marker"); }
        if (meine) sperre.ReleaseMutex(); fenster.Close();
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(Path.Combine(ziel, "TC Marker.exe")) { UseShellExecute = false, WorkingDirectory = ziel }); } catch (Exception) { } }

    /// Geschützter Ordner: Windows fragt um Erlaubnis. Nur das Kopieren läuft mit Rechten, die App startet danach wieder ohne,
    /// sonst ließe sich nichts mehr ins Fenster ziehen.
    static void MitErlaubnis(string ziel) {
        var start = new System.Diagnostics.ProcessStartInfo(Environment.ProcessPath!) { UseShellExecute = true, Verb = "runas", ArgumentList = { "--kopieren", ziel } };
        try { using var p = System.Diagnostics.Process.Start(start)!; p.WaitForExit(); if (p.ExitCode != 0) throw new InvalidOperationException(Sprache._t("Auch mit Erlaubnis ließ sich der Ordner nicht beschreiben.", "The folder could not be written even with permission.")); }
        catch (System.ComponentModel.Win32Exception x) when (x.NativeErrorCode == 1223) { throw new InvalidOperationException(Sprache._t("Der App-Ordner ist geschützt, und du hast die Änderung nicht zugelassen.", "The app folder is protected and you did not allow the change.")); } }
    static void Kopieren(string ziel) {
        SpracheLesen([], false);
        try { Updater.Ersetze(AppContext.BaseDirectory, ziel); }
        catch (Exception x) { MessageBox.Show(x.Message, "TC Marker"); Environment.Exit(1); } }

    /// Beim ersten Start gilt die Sprache vom System, danach die Wahl in den Einstellungen. Testläufe sind Deutsch, außer mit --sprache en.
    static void SpracheLesen(string[] args, bool test) {
        if (test) { int i = Array.IndexOf(args, "--sprache"); Sprache.Jetzt = i >= 0 && i + 1 < args.Length && args[i + 1] == "en" ? "en" : "de"; return; }
        try { var s = File.ReadAllText(Path.Combine(Ordner.Basis, "sprache.txt")).Trim(); if (s is "de" or "en") { Sprache.Jetzt = s; return; } } catch (Exception) { }
        Sprache.Jetzt = System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName is "de" or "gsw" ? "de" : "en"; } }
