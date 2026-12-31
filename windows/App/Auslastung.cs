using System.Runtime.InteropServices;
namespace TCMarker;

/// CPU, GPU und Speicher vom ganzen Rechner in Prozent, dazu der Anteil dieser App an der CPU. Die GPU kommt aus denselben Zählern wie im Task-Manager.
public sealed unsafe class Auslastung { readonly object sperre = new(); long leerAlt, allesAlt; double appAlt = -1, wannAlt; IntPtr abfrage, zaehler; bool gpuAus, gpuErst = true;
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long leer, out long kern, out long nutzer);
    [StructLayout(LayoutKind.Sequential)] struct Speicher { public uint Groesse, Last; public ulong A, B, C, D, E, F, G; } [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx(ref Speicher s);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhOpenQueryW(string? quelle, IntPtr nutzer, out IntPtr abfrage);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] static extern uint PdhAddEnglishCounterW(IntPtr abfrage, string pfad, IntPtr nutzer, out IntPtr zaehler);
    [DllImport("pdh.dll")] static extern uint PdhCollectQueryData(IntPtr abfrage);
    [DllImport("pdh.dll")] static extern uint PdhGetFormattedCounterArrayW(IntPtr zaehler, uint format, ref uint bytes, out uint anzahl, byte* puffer);
    [StructLayout(LayoutKind.Sequential)] struct Wert { public IntPtr Name; public uint Status; public double Zahl; }
    double? Cpu() { if (!GetSystemTimes(out var l, out var k, out var n)) return null; long alles = k + n, dl = l - leerAlt, da = alles - allesAlt; bool erst = allesAlt == 0; leerAlt = l; allesAlt = alles; return erst || da <= 0 ? null : Math.Clamp(100.0 * (da - dl) / da, 0, 100); }
    double? Gpu() { if (gpuAus) return null; if (abfrage == IntPtr.Zero && (PdhOpenQueryW(null, IntPtr.Zero, out abfrage) != 0 || PdhAddEnglishCounterW(abfrage, @"\GPU Engine(*)\Utilization Percentage", IntPtr.Zero, out zaehler) != 0)) { gpuAus = true; return null; }
        if (PdhCollectQueryData(abfrage) != 0) return null; if (gpuErst) { gpuErst = false; return null; } uint b = 0; PdhGetFormattedCounterArrayW(zaehler, 0x200, ref b, out _, null); if (b == 0) return null; var p = new byte[b]; var je = new Dictionary<string, double>();
        fixed (byte* q = p) { if (PdhGetFormattedCounterArrayW(zaehler, 0x200, ref b, out uint n, q) != 0) return null; var w = (Wert*)q; for (int i = 0; i < n; i++) { if (w[i].Status > 1) continue; var name = Marshal.PtrToStringUni(w[i].Name) ?? ""; int a = name.IndexOf("luid"); if (a < 0) continue; name = name[a..]; je[name] = je.GetValueOrDefault(name) + w[i].Zahl; } }
        return je.Count == 0 ? null : Math.Clamp(je.Values.Max(), 0, 100); }
    double? Eigene() { double c = System.Diagnostics.Process.GetCurrentProcess().TotalProcessorTime.TotalSeconds, w = Zeit.Jetzt, a = appAlt, v = wannAlt; appAlt = c; wannAlt = w; return a < 0 || w <= v ? null : (c - a) / (w - v) * 100 / Environment.ProcessorCount; }
    public object Stand() { lock (sperre) { var s = new Speicher { Groesse = (uint)sizeof(Speicher) }; double? ram = GlobalMemoryStatusEx(ref s) ? s.Last : null, gpu = null; try { gpu = Gpu(); } catch (Exception) { gpuAus = true; } return new { cpu = Cpu(), gpu, ram, app = Eigene() }; } } }
