using System.Net; using System.Net.NetworkInformation; using System.Net.Sockets; using System.Text; using System.Text.Json;
namespace TCMarker;

/// Fernsteuerung per OSC über UDP, für Companion und andere Programme. Ab Werk aus. Gegenstück zu quellen/Fern.swift.
/// Befehle kommen als /tcmarker/…, wer «/tcmarker/subscribe» schickt, bekommt den Stand zurück.
public sealed class Fern {
    public Action<string, object[]> Befehl = (_, _) => { };
    sealed class Hoerer(IPEndPoint ziel) { public IPEndPoint Ziel = ziel; public DateTime Zuletzt = DateTime.UtcNow; public bool Alles = true; }
    readonly object sperre = new(); Socket? socket; readonly Dictionary<string, Hoerer> hoerer = []; readonly Dictionary<string, byte[]> stand = [];
    string art = "aus", netz = "", gebunden = "", fehler = ""; int port = 9010; HashSet<string> erlaubt = [];
    public bool An { get { lock (sperre) return socket != null; } }
    public sealed record Netz(string Name, string Ip, string Titel);
    /// Netzwerke mit IPv4
    public static Netz[] Netze() { try { return NetworkInterface.GetAllNetworkInterfaces().Where(n => n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback).SelectMany(n => n.GetIPProperties().UnicastAddresses.Where(a => a.Address.AddressFamily == AddressFamily.InterNetwork).Select(a => new Netz(n.Name, a.Address.ToString(), n.Description))).ToArray(); } catch (NetworkInformationException) { return []; } }

    public void Stelle(string a, string n, int p, string nur) { lock (sperre) { if (p is < 1024 or > 65535) p = 9010; erlaubt = nur.Split([',', ';', ' '], StringSplitOptions.RemoveEmptyEntries).ToHashSet(); if (a != art || n != netz || p != port || socket == null) { art = a; netz = n; port = p; Oeffne(); } } }
    /// Läuft alle paar Sekunden: hat sich die Adresse vom gewählten Netzwerk geändert, oder war es weg
    public void Pruefe() { lock (sperre) { if (art == "aus") return; if (socket == null || art == "netz" && netz != "" && Netze().FirstOrDefault(x => x.Name == netz)?.Ip != gebunden) Oeffne(); } }
    void Schliesse() { socket?.Dispose(); socket = null; hoerer.Clear(); stand.Clear(); gebunden = ""; }
    void Oeffne() {
        Schliesse(); fehler = ""; if (art is not ("lokal" or "netz")) return; var ip = "0.0.0.0";
        if (art == "lokal") ip = "127.0.0.1"; else if (netz != "") { var n = Netze().FirstOrDefault(x => x.Name == netz); if (n == null) { fehler = Sprache._t($"Das gewählte Netzwerk {netz} ist gerade nicht da", $"The selected network {netz} is not available right now"); return; } ip = n.Ip; }
        var s = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
        try { if (OperatingSystem.IsWindows()) s.IOControl(unchecked((int)0x9800000C), [0, 0, 0, 0], null); /* ein verschwundener Empfänger soll den Empfang nicht abbrechen */ s.Bind(new IPEndPoint(IPAddress.Parse(ip), port)); }
        catch (SocketException x) { s.Dispose(); fehler = x.SocketErrorCode is SocketError.AddressAlreadyInUse or SocketError.AccessDenied ? Sprache._t($"Port {port} ist schon belegt, bitte einen anderen wählen", $"Port {port} is already in use, please choose another one") : x.Message; return; }
        socket = s; gebunden = ip; new Thread(() => Lies(s)) { IsBackground = true, Name = "OSC" }.Start(); }
    public object Status() { var n = Netze(); lock (sperre) { Alt(); var ips = art == "lokal" ? ["127.0.0.1"] : n.Where(x => netz == "" || x.Name == netz).Select(x => x.Ip).ToArray();
        return new { an = socket != null, fehler, ips, port, hoerer = hoerer.Values.Select(h => h.Ziel.Address.ToString()).Order().ToArray(), netze = n.Select(x => new { name = x.Name, ip = x.Ip, titel = x.Titel }).ToArray() }; } }
    void Alt() { var grenze = DateTime.UtcNow.AddSeconds(-10); foreach (var k in hoerer.Where(h => h.Value.Zuletzt < grenze).Select(h => h.Key).ToArray()) hoerer.Remove(k); }
    void Lies(Socket s) {
        var puffer = new byte[4096];
        while (true) {
            EndPoint von = new IPEndPoint(IPAddress.Any, 0); int n;
            try { n = s.ReceiveFrom(puffer, ref von); }
            catch (SocketException x) when (x.SocketErrorCode is SocketError.ConnectionReset or SocketError.MessageSize) { continue; }
            catch (Exception) { return; } // Socket wurde geschlossen
            var e = (IPEndPoint)von; var ip = e.Address.ToString();
            lock (sperre) if (erlaubt.Count > 0 && ip != "127.0.0.1" && ip != gebunden && !erlaubt.Contains(ip)) continue;
            foreach (var (a, v) in Entpacke(puffer.AsSpan(0, n).ToArray())) Verteile(a, v, e);
        }
    }
    void Verteile(string adresse, object[] v, IPEndPoint von) {
        if (PultSequence(adresse, v.Length > 2 ? v[2] as string : null) is { } m) { if (v.Length > 2 && v[0] is string && v[1] is int an && an > 0 && v[2] is string) Befehl("ma3", [m.Pool, m.Sequence, .. v[..3], m.Neu ? 1 : 0]); return; }
        if (!adresse.StartsWith("/tcmarker/", StringComparison.Ordinal)) return; var a = adresse[10..];
        if (a is "subscribe" or "unsubscribe") { var ziel = v.Length > 0 && v[0] is int p && p is > 0 and <= 65535 ? new IPEndPoint(von.Address, p) : von; var k = ziel.ToString();
            lock (sperre) { if (a == "unsubscribe") { hoerer.Remove(k); return; } Alt(); if (hoerer.ContainsKey(k) || hoerer.Count < 16) hoerer[k] = new Hoerer(ziel); } }
        else Befehl(a, v); }
    /// Der Stand aus der Oberfläche: Geändertes an alle, nach jedem «subscribe» einmal alles
    public void Sende(string json) {
        using var doc = JsonDocument.Parse(json);
        lock (sperre) { Alt(); if (socket == null || hoerer.Count == 0) { stand.Clear(); return; }
            var anders = new List<byte[]>();
            foreach (var x in doc.RootElement.EnumerateObject()) { var args = x.Value.ValueKind == JsonValueKind.Array ? x.Value.EnumerateArray().Select(Wert).ToArray() : [Wert(x.Value)]; var d = Packe("/tcmarker/" + x.Name, args); if (!stand.TryGetValue(x.Name, out var alt) || !alt.AsSpan().SequenceEqual(d)) { stand[x.Name] = d; anders.Add(d); } }
            foreach (var h in hoerer.Values) { foreach (var d in h.Alles ? stand.Values.ToList() : anders) try { socket.SendTo(d, h.Ziel); } catch (SocketException) { } h.Alles = false; } } }
    static object Wert(JsonElement e) => e.ValueKind switch { JsonValueKind.String => e.GetString()!, JsonValueKind.Number => e.GetDouble(), JsonValueKind.True => 1d, _ => 0d };

    /// Meldung der grandMA3, dass eine Sequence bedient wurde: /13.13.<Datapool>.6.<Sequence>, davor kann ein Prefix stehen
    public static (int Pool, int Sequence, bool Neu)? PultSequence(string adresse, string? text = null) {
        var t = adresse[(adresse.LastIndexOf('/') + 1)..].Split('.'); if (t.Length != 5 || t[0] != t[1] || !int.TryParse(t[0], out _) || !int.TryParse(t[3], out _) || !int.TryParse(t[2], out var p) || !int.TryParse(t[4], out var s)) return null;
        bool strich = text != null && System.Text.RegularExpressions.Regex.IsMatch(text, ";[0-9]"); if (t[0] == "13" && t[3] == "6") return (p, s, strich);
        // Die Zahlen sind Plätze im Objektbaum und verschieben sich je Version. Mit «Name;Nummer» ist es auf jeden Fall eine Sequence.
        return t[0] == "14" && t[3] == "7" || strich ? (p, s, true) : null; }

    // MARK: OSC
    public static byte[] Packe(string adresse, object[] args) {
        var daten = new MemoryStream(); var art = new StringBuilder(",");
        static void Text(Stream s, string t) { var b = Encoding.UTF8.GetBytes(t.Replace("\0", "")); s.Write(b); for (int i = b.Length % 4; i < 4; i++) s.WriteByte(0); }
        static void Zahl(Stream s, int z) { Span<byte> b = stackalloc byte[4]; System.Buffers.Binary.BinaryPrimitives.WriteInt32BigEndian(b, z); s.Write(b); }
        foreach (var a in args) if (a is string t) { art.Append('s'); Text(daten, t); } else { var w = Convert.ToDouble(a); if (w == Math.Round(w) && Math.Abs(w) < 2e9) { art.Append('i'); Zahl(daten, (int)w); } else { art.Append('f'); Zahl(daten, BitConverter.SingleToInt32Bits((float)w)); } }
        var aus = new MemoryStream(); Text(aus, adresse); Text(aus, art.ToString()); daten.WriteTo(aus); return aus.ToArray(); }
    /// Eine Nachricht oder ein Bundle
    public static List<(string, object[])> Entpacke(byte[] b, int tiefe = 0) {
        var aus = new List<(string, object[])>(); int i = 0;
        string? Text() { if (i >= b.Length) return null; int e = Array.IndexOf(b, (byte)0, i); if (e < 0) return null; var t = Encoding.UTF8.GetString(b, i, e - i); i = (e + 4) & ~3; return t; }
        int? Zahl() { if (i + 4 > b.Length) return null; var z = System.Buffers.Binary.BinaryPrimitives.ReadInt32BigEndian(b.AsSpan(i)); i += 4; return z; }
        var a = Text(); if (a == null) return aus;
        if (a == "#bundle") { i += 8; while (tiefe < 4 && Zahl() is int n && n > 0 && n <= b.Length - i) { aus.AddRange(Entpacke(b.AsSpan(i, n).ToArray(), tiefe + 1)); i += n; } return aus; }
        var v = new List<object>();
        if (Text() is { } arten && arten.StartsWith(',')) foreach (var c in arten.Skip(1)) {
            if (c == 'i' && Zahl() is int z) v.Add(z); else if (c == 'f' && Zahl() is int f) { double d = BitConverter.Int32BitsToSingle(f); if (double.IsFinite(d)) v.Add(d); } else if (c == 's' && Text() is { } t) v.Add(t); else if (c == 'T') v.Add(1); else if (c == 'F') v.Add(0); else break; }
        aus.Add((a, v.ToArray())); return aus; }
}
