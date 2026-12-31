using System.Runtime.InteropServices; using NAudio.Midi;
namespace TCMarker;

/// MTC über die normalen Windows-MIDI-Anschlüsse. Einen eigenen virtuellen Eingang kann eine App unter Windows nicht anlegen, dafür gibt es loopMIDI.
public sealed class Midi { public readonly MtcGeber Geber = new(); readonly object sperre = new(); readonly Dictionary<string, MidiOut?> aus = []; volatile string[] ziele = []; volatile bool neu; MidiIn? ein; MtcLeser? leser; public string EinName = "", EinFehler = ""; double geprueft; public string AusFehler = "";
    [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint ms);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateWaitableTimerEx(IntPtr a, string? n, uint f, uint z);
    [DllImport("kernel32.dll")] static extern bool SetWaitableTimer(IntPtr t, in long wann, int p, IntPtr r, IntPtr a, bool w);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [StructLayout(LayoutKind.Sequential)] struct Drossel { public uint Version, Maske, Stand; }
    [DllImport("kernel32.dll")] static extern bool SetProcessInformation(IntPtr p, int art, in Drossel d, int n);
    [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
    public Midi() { // Windows 11 drosselt sonst Zeitgeber, sobald das Fenster verdeckt ist, z. B. von der onPC
        SetProcessInformation(GetCurrentProcess(), 4, new Drossel { Version = 1, Maske = 5, Stand = 0 }, Marshal.SizeOf<Drossel>()); timeBeginPeriod(1); Geber.Sende = Sende;
        new Thread(() => { var t = CreateWaitableTimerEx(IntPtr.Zero, null, 2, 0x1F0003); while (true) { if (neu) Oeffne(); double w = 0.008; try { w = Geber.Takt(); } catch (Exception) { } w = Math.Clamp(w, 0.0002, 0.008); if (t == IntPtr.Zero) Thread.Sleep(1); else { SetWaitableTimer(t, -(long)(w * 1e7), 0, IntPtr.Zero, IntPtr.Zero, false); WaitForSingleObject(t, 50); } } }) { IsBackground = true, Priority = ThreadPriority.Highest, Name = "MTC" }.Start(); }
    public static List<string> AusNamen() => Enumerable.Range(0, MidiOut.NumberOfDevices).Select(i => { try { return MidiOut.DeviceInfo(i).ProductName; } catch (Exception) { return ""; } }).ToList();
    public static List<string> EinNamen() => Enumerable.Range(0, MidiIn.NumberOfDevices).Select(i => { try { return MidiIn.DeviceInfo(i).ProductName; } catch (Exception) { return ""; } }).ToList();
    public void Ziele(string[] z) { if (!z.Order().SequenceEqual(ziele.Order())) { ziele = z; neu = true; } }
    void Oeffne() { neu = false; var z = ziele; foreach (var n in aus.Keys.Where(n => !z.Contains(n) || aus[n] == null).ToArray()) { Weg(aus[n]); aus.Remove(n); } var l = AusNamen(); string f = ""; foreach (var n in z.Where(n => !aus.ContainsKey(n))) { int i = l.IndexOf(n); try { aus[n] = i < 0 ? null : new MidiOut(i); if (i < 0) f = _t($"{n} ist nicht da", $"{n} is not there"); } catch (Exception) { aus[n] = null; f = _t($"{n} ist von einem anderen Programm belegt", $"{n} is used by another program"); } } AusFehler = f; }
    /// Anschlüsse, die beim Start gefehlt haben, erneut versuchen
    public void Pruefe() { if (Zeit.Jetzt - geprueft < 3) return; geprueft = Zeit.Jetzt; if (AusFehler != "") neu = true; if (EinName == "") return; if (ein != null && !EinNamen().Contains(EinName)) { Weg(ein); ein = null; EinFehler = _t("ist nicht da", "is not there"); } if (ein == null) Hoere(EinName); }
    void Sende(byte[] b) { List<string>? tot = null; foreach (var (n, m) in aus) { if (m == null) continue; try { if (b[0] == 0xF1) m.Send(b[0] | b[1] << 8); else m.SendBuffer(b); } catch (Exception) { (tot ??= []).Add(n); } } if (tot != null) foreach (var n in tot) { var m = aus[n]; aus[n] = null; AusFehler = n + _t(" antwortet nicht", " does not respond"); Weg(m); } }
    /// Abgezogene Anschlüsse nebenbei schließen, der Treiber kann dabei hängen
    static void Weg(IDisposable? d) => Task.Run(() => { try { d?.Dispose(); } catch (Exception) { } });
    public void Hoere(string name) { if (ein != null && name == EinName) return; if (ein != null) { try { ein.Stop(); ein.Dispose(); } catch (Exception) { } ein = null; } if (name != EinName) leser = null; EinName = name; EinFehler = ""; if (name == "") return; int i = EinNamen().IndexOf(name); if (i < 0) { EinFehler = _t("ist nicht da", "is not there"); return; }
        try { var l = leser ?? new MtcLeser(name); var m = new MidiIn(i); m.CreateSysexBuffers(256, 4); m.MessageReceived += (_, e) => { if ((e.RawMessage & 0xFF) == 0xF1) l.Viertel((byte)(e.RawMessage >> 8), Zeit.Jetzt); }; m.SysexMessageReceived += (_, e) => l.Ganz(e.SysexBytes, Zeit.Jetzt); m.Start(); ein = m; leser = l; } catch (Exception) { EinFehler = _t("ist von einem anderen Programm belegt", "is used by another program"); } }
    public object Stand() { var s = leser?.Stand(); return new { quellen = s == null ? [] : new[] { s }, ports = EinName == "" ? [] : new[] { EinName + (EinFehler == "" ? "" : ", " + EinFehler) } }; } }
