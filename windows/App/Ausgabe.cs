using System.Reflection; using System.Runtime.InteropServices; using NAudio.CoreAudioApi; using NAudio.Wave;
namespace TCMarker;

/// Verbindet den Mischer mit WASAPI oder ASIO. Die Songzeit kommt aus der Uhr des Geräts.
public sealed class Ausgabe { public readonly Mischer M = new(); public Action<string> Meldung = _ => { }; public string Geraet = ""; public volatile int Kanaele = 2; public double Zittern, Pause; double letzter; volatile Lauf? lauf; AsioOut? asio; double rate, asioZeit; volatile bool asioNeu; public bool Offen => lauf != null || asio != null;
    sealed class Lauf { public volatile bool Ende; public Thread? T; }
    public record Info(string uid, string name, int kanaele, bool standard);
    static string Name(MMDevice d) { try { return d.FriendlyName; } catch (Exception) { return _t("Audiogerät", "Audio device"); } }
    static int Zahl(MMDevice d) { try { return d.AudioClient.MixFormat.Channels; } catch (Exception) { return 0; } }
    static List<Info>? asioListe;
    public static List<Info> Geraete(bool ein) { var l = new List<Info>(); using var e = new MMDeviceEnumerator(); var f = ein ? DataFlow.Capture : DataFlow.Render; string std = ""; try { using var s = e.GetDefaultAudioEndpoint(f, Role.Multimedia); std = s.ID; } catch (COMException) { }
        foreach (var d in e.EnumerateAudioEndPoints(f, DeviceState.Active)) using (d) { int k = Zahl(d); if (k > 0) l.Add(new Info(d.ID, Name(d), k, d.ID == std)); }
        if (!ein) { asioListe ??= AsioNamen(); l.AddRange(asioListe); } return l; }
    static List<Info> AsioNamen() { try { return AsioOut.GetDriverNames().Select(n => new Info("asio:" + n, "ASIO: " + n, 0, false)).ToList(); } catch (Exception) { return []; } }

    public void Setze(Stem[] s, float[] g, double r) { M.Setze(s, g, r); if (r != rate || (lauf == null && asio == null)) { rate = r; Oeffne(Geraet); } }
    /// Muss im Fenster-Thread laufen, ASIO verlangt das.
    public void Oeffne(string uid) { Geraet = uid; asioNeu = false; if (lauf is Lauf alt) { alt.Ende = true; alt.T?.Join(1500); lauf = null; } if (asio != null) { try { asio.Dispose(); } catch (Exception) { } asio = null; } if (rate == 0) rate = 44100;
        if (uid.StartsWith("asio:")) { try { OeffneAsio(uid[5..]); return; } catch (Exception e) { Meldung(_t($"ASIO-Treiber {uid[5..]} startet nicht: {e.Message}", $"ASIO driver {uid[5..]} does not start: {e.Message}")); } }
        var l = new Lauf(); var bereit = new ManualResetEventSlim(); l.T = new Thread(() => Wasapi(l, uid.StartsWith("asio:") ? "" : uid, rate, bereit)) { IsBackground = true, Name = "Audio", Priority = ThreadPriority.Highest }; l.T.SetApartmentState(ApartmentState.MTA); lauf = l; l.T.Start(); bereit.Wait(1500); }

    [DllImport("avrt.dll", CharSet = CharSet.Unicode)] static extern IntPtr AvSetMmThreadCharacteristics(string name, ref int index);
    unsafe void Wasapi(Lauf l, string uid, double r, ManualResetEventSlim bereit) { int idx = 0; AvSetMmThreadCharacteristics("Pro Audio", ref idx); bool gemeldet = false;
        while (!l.Ende) { AudioClient? c = null; try { using var en = new MMDeviceEnumerator(); MMDevice? d = null; if (uid != "") try { d = en.GetDevice(uid); if (d.State != DeviceState.Active) d = null; } catch (Exception) { }
                if (d == null) { d = en.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia); if (uid != "" && !gemeldet) { gemeldet = true; Meldung(_t($"Audio-Gerät nicht angeschlossen, nutze {Name(d)}", $"Audio device not connected, using {Name(d)}")); } }
                var dev = d.ID; c = d.AudioClient; var f = c.MixFormat; int k = f.Channels; // Format des Geräts mit der Rate vom Song, Windows wandelt den Rest
                foreach (var (n, v) in new[] { ("sampleRate", (int)r), ("averageBytesPerSecond", (int)r * f.BlockAlign) }) typeof(WaveFormat).GetField(n, BindingFlags.NonPublic | BindingFlags.Instance)!.SetValue(f, v);
                c.Initialize(AudioClientShareMode.Shared, AudioClientStreamFlags.EventCallback | AudioClientStreamFlags.AutoConvertPcm | AudioClientStreamFlags.SrcDefaultQuality, 800000, 0, f, Guid.Empty);
                using var ev = new AutoResetEvent(false); c.SetEventHandle(ev.SafeWaitHandle.DangerousGetHandle()); int groesse = c.BufferSize; var rc = c.AudioRenderClient; var uhr = c.AudioClockClient; double takt = uhr.Frequency; long geschrieben = 0; double glatt = 0; int weit = 0; Kanaele = k; double geprueft = 0; bereit.Set();
                void Fuelle() { int n = groesse - c.CurrentPadding; if (n <= 0) return; double jetzt = Zeit.Jetzt, gehoert = 0; if (uhr.GetPosition(out ulong p, out ulong qpc) && p > 0) gehoert = p / takt + jetzt - qpc / 1e7; var ptr = rc.GetBuffer(n); double h = jetzt - gehoert; if (geschrieben > r) { Zittern = Math.Max(Zittern, Math.Abs(h - glatt)); Pause = Math.Max(Pause, jetzt - letzter); } letzter = jetzt; weit = Math.Abs(h - glatt) > .012 ? weit + 1 : 0; if (geschrieben == 0 || weit > 12) { glatt = h; weit = 0; } else glatt += (h - glatt) * (geschrieben < r ? .1 : .004); /* Startzeitpunkt des Stroms, geglättet: Die Geräteuhr zittert je nach Treiber um Millisekunden */ M.Rendere(new Span<float>((void*)ptr, n * k), n, k, glatt + geschrieben / r); rc.ReleaseBuffer(n, AudioClientBufferFlags.None); geschrieben += n; }
                Fuelle(); c.Start();
                while (!l.Ende) { ev.WaitOne(100); Fuelle(); if (Zeit.Jetzt - geprueft > 2) { geprueft = Zeit.Jetzt; // Standardgerät gewechselt oder gewähltes Gerät wieder da
                        if (uid == "" || dev != uid) { using var s = en.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia); bool da = false; if (uid != "") try { using var w = en.GetDevice(uid); da = w.State == DeviceState.Active; } catch (Exception) { } if (da || s.ID != dev) break; } } }
                c.Stop(); } catch (Exception e) { if (!gemeldet && !l.Ende) { gemeldet = true; Meldung(e is COMException { HResult: unchecked((int)0x88890004) } ? _t("Audio-Gerät ist weg, suche ein anderes", "Audio device is gone, looking for another one") : e is COMException { HResult: unchecked((int)0x80070490) } ? _t("Kein Audio-Ausgang gefunden", "No audio output found") : _t("Audio-Ausgang lässt sich nicht öffnen: ", "Cannot open the audio output: ") + e.Message); } bereit.Set(); if (!l.Ende) Thread.Sleep(700); } finally { try { c?.Dispose(); } catch (Exception) { } } } }

    sealed class AsioQuelle(Ausgabe a, WaveFormat f, Func<double> latenz) : IWaveProvider { public WaveFormat WaveFormat => f; public int Read(byte[] b, int o, int n) { int k = f.Channels, fr = n / 4 / k; Volatile.Write(ref a.asioZeit, Zeit.Jetzt); a.M.Rendere(MemoryMarshal.Cast<byte, float>(b.AsSpan(o, n)), fr, k, Zeit.Jetzt + latenz()); return n; } }
    /// Läuft regelmäßig im Fenster-Thread: Meldet sich der ASIO-Treiber ab oder holt er 2 s keinen Ton mehr, neu öffnen
    public void Pruefe() { if (asio == null || !asioNeu && Zeit.Jetzt - Volatile.Read(ref asioZeit) < 2) return; Meldung(_t("ASIO-Gerät hat sich abgemeldet, öffne es neu", "ASIO device dropped out, reopening it")); Oeffne(Geraet); }
    void OeffneAsio(string name) { var o = new AsioOut(name); try { if (!o.IsSampleRateSupported((int)rate)) throw new Fehler(_t($"{rate} Hz kann das Gerät nicht", $"The device cannot do {rate} Hz")); int k = Math.Min(64, o.DriverOutputChannelCount); double lat = 0; o.Init(new AsioQuelle(this, WaveFormat.CreateIeeeFloatWaveFormat((int)rate, k), () => lat)); lat = o.PlaybackLatency / rate; Kanaele = k; o.PlaybackStopped += (_, _) => { if (asio == o) asioNeu = true; }; o.DriverResetRequest += (_, _) => asioNeu = true; asioZeit = Zeit.Jetzt; o.Play(); asio = o; } catch { o.Dispose(); throw; } }
}

/// LTC von einem Audio-Eingang
public sealed class LtcEin { public readonly LtcSucher S = new(); WasapiCapture? auf; double geprueft, datenZeit;
    public void Waehle(string uid) { if (uid == S.Uid && (auf != null || uid == "")) return; Schliesse(); if (uid != S.Uid) S.Vergiss(); S.Uid = uid; S.Fehler = ""; if (uid != "") Oeffne(); }
    void Schliesse() { var a = auf; auf = null; if (a != null) { try { a.StopRecording(); a.Dispose(); } catch (Exception) { } } }
    void Oeffne() { geprueft = Zeit.Jetzt; try { using var en = new MMDeviceEnumerator(); var d = en.GetDevice(S.Uid); if (d.State != DeviceState.Active) { S.Fehler = _t("Gerät nicht angeschlossen", "Device not connected"); return; }
            var a = new WasapiCapture(d, true, 20); var f = a.WaveFormat; if (f.BitsPerSample != 32) { a.Dispose(); S.Fehler = _t("Format des Eingangs passt nicht", "Input format not suitable"); return; } S.Neu(f.Channels, f.SampleRate);
            var gl = new Taktglaetter(); a.DataAvailable += (_, e) => { double jetzt = Zeit.Jetzt; int n = e.BytesRecorded / f.BlockAlign; if (n == 0) return; datenZeit = jetzt; S.Lies(MemoryMarshal.Cast<byte, float>(e.Buffer.AsSpan(0, n * f.BlockAlign)), f.Channels, gl.Zeit(n, f.SampleRate, jetzt)); };
            a.RecordingStopped += (_, _) => { if (auf == a) auf = null; }; a.StartRecording(); auf = a; S.Fehler = ""; }
        catch (Exception e) { S.Fehler = e is UnauthorizedAccessException || e.HResult == unchecked((int)0x80070005) ? _t("Windows sperrt den Eingang. Freigeben unter Einstellungen, Datenschutz, Mikrofon", "Windows blocks the input. Allow it in Settings, Privacy, Microphone") : e.HResult == unchecked((int)0x80070490) ? _t("Gerät nicht angeschlossen", "Device not connected") : _t("Eingang lässt sich nicht öffnen", "Cannot open the input"); } }
    public object Stand() { if (S.Uid != "" && auf == null && Zeit.Jetzt - geprueft > 1.5) Oeffne(); return S.Stand(); } }
