using System.Numerics; using System.Runtime.InteropServices;
namespace TCMarker;

public class Fehler(string t) : Exception(t);

/// Komplexe FFT (Radix 2) mit getrenntem Real- und Imaginärteil, ohne Skalierung.
public sealed class Fft {
    public readonly int N; readonly int lg; readonly int[] tausch; readonly float[] co, si;
    public Fft(int mind) { lg = 4; while (1 << lg < mind) lg++; N = 1 << lg; tausch = new int[N]; for (int i = 0; i < N; i++) tausch[i] = (int)(Umkehr((uint)i) >> (32 - lg));
        co = new float[N]; si = new float[N]; // Drehfaktoren je Stufe hintereinander: Stufe mit halber Länge h liegt ab Index h
        for (int h = 1; h < N; h <<= 1) for (int k = 0; k < h; k++) { double w = -Math.PI * k / h; co[h + k] = (float)Math.Cos(w); si[h + k] = (float)Math.Sin(w); } }
    static uint Umkehr(uint v) { v = (v >> 1) & 0x55555555 | (v & 0x55555555) << 1; v = (v >> 2) & 0x33333333 | (v & 0x33333333) << 2; v = (v >> 4) & 0x0F0F0F0F | (v & 0x0F0F0F0F) << 4; return BinaryPrimitivesTausch(v); }
    static uint BinaryPrimitivesTausch(uint v) => System.Buffers.Binary.BinaryPrimitives.ReverseEndianness(v);
    public void Vor(float[] re, float[] im) {
        for (int i = 0; i < N; i++) { int j = tausch[i]; if (j > i) { (re[i], re[j]) = (re[j], re[i]); (im[i], im[j]) = (im[j], im[i]); } }
        int V = Vector<float>.Count;
        for (int h = 1; h < N; h <<= 1) for (int s = 0; s < N; s += 2 * h) {
            int k = 0;
            if (h >= V) for (; k <= h - V; k += V) {
                var c = new Vector<float>(co, h + k); var d = new Vector<float>(si, h + k); var br = new Vector<float>(re, s + h + k); var bi = new Vector<float>(im, s + h + k);
                var tr = br * c - bi * d; var ti = br * d + bi * c; var ar = new Vector<float>(re, s + k); var ai = new Vector<float>(im, s + k);
                (ar + tr).CopyTo(re, s + k); (ai + ti).CopyTo(im, s + k); (ar - tr).CopyTo(re, s + h + k); (ai - ti).CopyTo(im, s + h + k); }
            for (; k < h; k++) { float c = co[h + k], d = si[h + k], br = re[s + h + k], bi = im[s + h + k], tr = br * c - bi * d, ti = br * d + bi * c, ar = re[s + k], ai = im[s + k];
                re[s + k] = ar + tr; im[s + k] = ai + ti; re[s + h + k] = ar - tr; im[s + h + k] = ai - ti; } } }
    public void Rueck(float[] re, float[] im) => Vor(im, re);
}

/// Energie je Frequenzband eines reellen Fensters, gleich skaliert wie vDSP auf dem Mac (Faktor 4).
public sealed class Spektrum { readonly int n, halb; readonly Fft f; readonly float[] re, im, co, si;
    public Spektrum(int n) { this.n = n; halb = n / 2; f = new Fft(halb); re = new float[halb]; im = new float[halb]; co = new float[halb]; si = new float[halb]; for (int k = 0; k < halb; k++) { co[k] = (float)Math.Cos(2 * Math.PI * k / n); si[k] = (float)Math.Sin(2 * Math.PI * k / n); } }
    public void Energien(float[] x, float[] mag) {
        for (int i = 0; i < halb; i++) { re[i] = x[2 * i]; im[i] = x[2 * i + 1]; } f.Vor(re, im);
        mag[0] = 4 * (re[0] + im[0]) * (re[0] + im[0]);
        for (int k = 1; k < halb; k++) { int j = halb - k; float gr = (re[k] + re[j]) / 2, gi = (im[k] - im[j]) / 2, ur = (im[k] + im[j]) / 2, ui = (re[j] - re[k]) / 2;
            float xr = gr + ur * co[k] + ui * si[k], xi = gi + ui * co[k] - ur * si[k]; mag[k] = 4 * (xr * xr + xi * xi); } }
    /// Hann-Fenster in der Normierung von vDSP_HANN_NORM
    public static float[] Hann(int n) { var w = new float[n]; for (int i = 0; i < n; i++) w[i] = (float)(0.8164965809 * (1 - Math.Cos(2 * Math.PI * i / n))); return w; }
    public static float Skalar(ReadOnlySpan<float> a, ReadOnlySpan<float> b) { var va = MemoryMarshal.Cast<float, Vector<float>>(a); var vb = MemoryMarshal.Cast<float, Vector<float>>(b); var s = Vector<float>.Zero; for (int i = 0; i < va.Length; i++) s += va[i] * vb[i];
        float r = Vector.Sum(s); for (int i = va.Length * Vector<float>.Count; i < a.Length; i++) r += a[i] * b[i]; return r; }
}
