using System.Diagnostics; using System.IO.Compression; using System.Net; using System.Net.Http.Headers; using System.Security.Cryptography; using System.Text; using System.Text.Json;
namespace TCMarker;

/// Neue Versionen von GitHub: beim Start prüfen, laden, Unterschrift prüfen, Dateien ersetzen. Gegenstück zu quellen/Update.swift.
/// Installiert wird nur, was zum öffentlichen Schlüssel hier passt. Wer nur ins Repo schreiben darf, kann also nichts unterschieben.
public sealed class Updater {
    public const string Repo = "MonnoTV/TC-Marker";
    /// Client ID der GitHub App für die Anmeldung. Nicht geheim. Leer heißt: keine Anmeldung möglich.
    const string AppId = "";
    /// Der zweite ist die Reserve für den Fall, dass der erste Schlüssel verloren geht
    static readonly string[] Schluessel = ["MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAErCdSeL+tx4KfZ7egykDO08C19VBqATjoZNntBpi2GA3cEUm1gfYk2f5c7GRV+/Z4EJvlg6gSoejLWRCd2m6TWQ==",
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEs2cMhq2N7ky0+LG97VYm4FdM3s7TzMUvtomHe/6UOIYpggdT+HL0V6zWK3i6zf/Q1UgL3mhczNuIA/kQhqBNmQ=="];

    public sealed record Zugang(string Token, string? Erneuern, string? Name);
    sealed record Paket(string datei, string sha256, long groesse);
    sealed record Manifest(string version, Paket windows, Dictionary<string, string[]> neu);

    /// Ereignisse an die Oberfläche (Fortschritt, Anmeldung)
    public Action<string, object> Melde = (_, _) => { };
    readonly HttpClient netz = new() { Timeout = TimeSpan.FromMinutes(30) };
    readonly Uri api, seite; readonly string clientId, tokenDatei; readonly Func<byte[], byte[]> zu, auf;
    public readonly string Version;
    Manifest? manifest; Uri? paketUrl; string? fertig; CancellationTokenSource? anmeldung; Task<string>? laedt; readonly SemaphoreSlim erneuert = new(1);

    /// zu und auf verschlüsseln den Zugang auf der Platte (unter Windows DPAPI)
    public Updater(string version, string tokenDatei, Func<byte[], byte[]> zu, Func<byte[], byte[]> auf, string? api = null, string? web = null, string? client = null) {
        Version = version; this.tokenDatei = tokenDatei; this.zu = zu; this.auf = auf; this.api = new Uri(api ?? "https://api.github.com"); seite = new Uri(web ?? "https://github.com"); clientId = client ?? AppId; }
    public Uri Anmeldeseite => new(seite, "login/device");

    Zugang? Gespeichert {
        get { try { return JsonSerializer.Deserialize<Zugang>(auf(File.ReadAllBytes(tokenDatei))); } catch (Exception) { return null; } }
        set { try { if (value == null) File.Delete(tokenDatei); else File.WriteAllBytes(tokenDatei, zu(JsonSerializer.SerializeToUtf8Bytes(value))); } catch (Exception) { } } }
    public object Stand() { var z = Gespeichert; return new { angemeldet = z != null, name = z?.Name ?? "", moeglich = clientId != "" }; }
    public void Abbrechen() { anmeldung?.Cancel(); anmeldung = null; }
    public void Abmelden() { Abbrechen(); Gespeichert = null; }

    async Task<HttpResponseMessage> Sende(Uri u, string art, CancellationToken stopp = default) {
        var q = new HttpRequestMessage(HttpMethod.Get, u); q.Headers.Accept.ParseAdd(art); q.Headers.UserAgent.ParseAdd("TC-Marker");
        // .NET nimmt Authorization bei einer Umleitung selbst wieder weg
        if (Gespeichert is { } z && u.Host == api.Host) q.Headers.Authorization = new AuthenticationHeaderValue("Bearer", z.Token);
        return await netz.SendAsync(q, HttpCompletionOption.ResponseHeadersRead, stopp); }
    async Task<HttpResponseMessage> Hole(Uri u, string art) {
        using var frist = new CancellationTokenSource(TimeSpan.FromSeconds(20)); var benutzt = Gespeichert?.Token; var r = await Sende(u, art, frist.Token);
        if (r.StatusCode == HttpStatusCode.Unauthorized && benutzt != null) { r.Dispose(); await Erneuere(benutzt); r = await Sende(u, art, frist.Token); }
        return r; }
    async Task<byte[]> Inhalt(Uri u) { using var r = await Hole(u, "application/octet-stream"); r.EnsureSuccessStatusCode(); return await r.Content.ReadAsByteArrayAsync(); }
    async Task<JsonElement> Formular(string pfad, Dictionary<string, string> felder) {
        using var frist = new CancellationTokenSource(TimeSpan.FromSeconds(20)); var q = new HttpRequestMessage(HttpMethod.Post, new Uri(seite, pfad)) { Content = new FormUrlEncodedContent(felder) }; q.Headers.Accept.ParseAdd("application/json"); q.Headers.UserAgent.ParseAdd("TC-Marker");
        using var r = await netz.SendAsync(q, frist.Token); return JsonDocument.Parse(await r.Content.ReadAsStringAsync()).RootElement.Clone(); }
    static string? T(JsonElement e, string k) => e.ValueKind == JsonValueKind.Object && e.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
    /// Nur einer erneuert. Gelöscht wird der Zugang erst, wenn GitHub ihn ausdrücklich ablehnt, nie bei Netzfehlern.
    async Task Erneuere(string alt) {
        await erneuert.WaitAsync();
        try {
            if (Gespeichert is not { } z || z.Token != alt) return;
            if (z.Erneuern is not { } e) { Gespeichert = null; return; }
            var j = await Formular("login/oauth/access_token", new() { ["client_id"] = clientId, ["grant_type"] = "refresh_token", ["refresh_token"] = e });
            if (T(j, "access_token") is { } t) Gespeichert = new(t, T(j, "refresh_token"), z.Name); else if (T(j, "error") != null) Gespeichert = null; }
        catch (Exception) { }
        finally { erneuert.Release(); } }

    /// Anmelden über GitHub «device flow»: Der Code wird im Browser eingegeben, hier wird solange gewartet
    public async Task<object> Anmelden() {
        Abbrechen(); var j = await Formular("login/device/code", new() { ["client_id"] = clientId });
        if (T(j, "device_code") is not { } geheim || T(j, "user_code") is not { } code) throw new InvalidOperationException(Sprache._t("GitHub nimmt die Anmeldung nicht an", "GitHub does not accept the sign-in"));
        int dauer = j.TryGetProperty("expires_in", out var d) ? d.GetInt32() : 900, pause = j.TryGetProperty("interval", out var i) ? i.GetInt32() : 5;
        var stopp = anmeldung = new CancellationTokenSource(); _ = Warte(geheim, pause, DateTime.UtcNow.AddSeconds(dauer), stopp.Token); return new { code }; }
    async Task Warte(string geheim, int pause, DateTime ende, CancellationToken stopp) {
        var abgelaufen = Sprache._t("Die Anmeldung ist abgelaufen, bitte nochmal", "The sign-in expired, please try again");
        while (!stopp.IsCancellationRequested && DateTime.UtcNow < ende) {
            try { await Task.Delay(pause * 1000, stopp); } catch (OperationCanceledException) { return; }
            JsonElement r; try { r = await Formular("login/oauth/access_token", new() { ["client_id"] = clientId, ["device_code"] = geheim, ["grant_type"] = "urn:ietf:params:oauth:grant-type:device_code" }); } catch (Exception) { continue; }
            if (stopp.IsCancellationRequested) return;
            if (T(r, "access_token") is { } t) {
                var z = new Zugang(t, T(r, "refresh_token"), null); Gespeichert = z;
                try { using var u = await Hole(new Uri(api, "user"), "application/vnd.github+json"); if (u.IsSuccessStatusCode) { z = z with { Name = T(JsonDocument.Parse(await u.Content.ReadAsStringAsync()).RootElement, "login") }; Gespeichert = z; } } catch (Exception) { }
                Melde("github", new { ok = true, name = z.Name ?? "" }); return; }
            switch (T(r, "error")) {
                case "authorization_pending": break;
                case "slow_down": pause += 5; break;
                case "access_denied": Melde("github", new { ok = false, text = Sprache._t("Auf GitHub abgelehnt", "Denied on GitHub") }); return;
                default: Melde("github", new { ok = false, text = abgelaufen }); return; } }
        if (!stopp.IsCancellationRequested) Melde("github", new { ok = false, text = abgelaufen }); }

    static bool Neuer(string a, string b) => System.Version.TryParse(a, out var x) && System.Version.TryParse(b, out var y) && x > y;

    public async Task<object> Pruefe() {
        try {
            using var r = await Hole(new Uri(api, $"repos/{Repo}/releases/latest"), "application/vnd.github+json");
            if (r.StatusCode == HttpStatusCode.NotFound) return new { stand = Gespeichert == null ? "anmelden" : "keinZugriff", eigene = Version };
            r.EnsureSuccessStatusCode(); var teile = JsonDocument.Parse(await r.Content.ReadAsStringAsync()).RootElement.GetProperty("assets").EnumerateArray().ToDictionary(a => a.GetProperty("name").GetString()!, a => new Uri(a.GetProperty("url").GetString()!));
            if (!teile.TryGetValue("update.json", out var mu) || !teile.TryGetValue("update.json.sig", out var su)) return new { stand = "aktuell", eigene = Version };
            byte[] text = await Inhalt(mu), zeichen = await Inhalt(su);
            bool echt = Schluessel.Any(b => { using var k = ECDsa.Create(); k.ImportSubjectPublicKeyInfo(Convert.FromBase64String(b), out _); return k.VerifyData(text, zeichen, HashAlgorithmName.SHA256, DSASignatureFormat.Rfc3279DerSequence); });
            if (!echt) throw new InvalidOperationException(Sprache._t("Die Unterschrift vom Update stimmt nicht, es wird nicht geladen", "The update signature is wrong, it will not be downloaded"));
            var m = JsonSerializer.Deserialize<Manifest>(text)!;
            if (!Neuer(m.version, Version)) return new { stand = "aktuell", eigene = Version };
            if (!teile.TryGetValue(m.windows.datei, out var p)) throw new InvalidOperationException(Sprache._t("Im Release fehlt die Datei für Windows", "The release has no file for Windows"));
            if (manifest?.version != m.version) fertig = null;
            manifest = m; paketUrl = p;
            return new { stand = "neu", m.version, eigene = Version, neu = m.neu.GetValueOrDefault(Sprache.Jetzt) ?? m.neu.GetValueOrDefault("de") ?? [], m.windows.groesse };
        } catch (Exception x) when (x is HttpRequestException { StatusCode: null } or OperationCanceledException) { return new { stand = "offline", eigene = Version, text = x.Message }; }
        catch (Exception x) { return new { stand = "fehler", eigene = Version, text = x.Message }; } }

    /// Darf die App in ihren Ordner schreiben? Unter «C:\\Programme» zum Beispiel nur mit Erlaubnis von Windows.
    public static bool Schreibbar(string ordner) { try { var p = Path.Combine(ordner, "update.probe"); File.WriteAllText(p, ""); File.Delete(p); return true; } catch (Exception x) when (x is UnauthorizedAccessException or IOException) { return false; } }

    /// Lädt und entpackt nach %TEMP%, ersetzt noch nichts. Gibt den Ordner mit der neuen App zurück.
    public Task<string> Lade() => laedt is { IsCompleted: false } l ? l : laedt = LadeEinmal(); // ein zweiter Klick wartet mit
    async Task<string> LadeEinmal() {
        if (manifest is not { } m || paketUrl == null) throw new InvalidOperationException(Sprache._t("Erst nach Updates suchen", "Check for updates first"));
        if (fertig != null && Directory.Exists(fertig)) return fertig;
        var basis = Path.Combine(Path.GetTempPath(), "TCMarkerUpdate", m.version + "-" + Environment.ProcessId); if (Directory.Exists(basis)) Directory.Delete(basis, true); Directory.CreateDirectory(basis);
        var zip = Path.Combine(basis, "update.zip");
        // Abbruch, wenn eine Minute lang nichts kommt
        using var still = new CancellationTokenSource(TimeSpan.FromSeconds(60));
        using (var r = await Sende(paketUrl, "application/octet-stream", still.Token)) {
            r.EnsureSuccessStatusCode();
            await using var ein = await r.Content.ReadAsStreamAsync(); await using var aus = File.Create(zip);
            var puffer = new byte[81920]; long da = 0; int n, zuletzt = -1; var takt = Stopwatch.StartNew();
            while ((n = await ein.ReadAsync(puffer, still.Token)) > 0) { still.CancelAfter(TimeSpan.FromSeconds(60)); await aus.WriteAsync(puffer.AsMemory(0, n)); da += n; var p = (int)Math.Min(100, da * 100 / Math.Max(1, m.windows.groesse)); if (p != zuletzt && takt.ElapsedMilliseconds > 150) { zuletzt = p; takt.Restart(); Melde("update", new { prozent = p }); } } }
        await using (var f = File.OpenRead(zip)) if (f.Length != m.windows.groesse || Convert.ToHexString(await SHA256.HashDataAsync(f)).ToLowerInvariant() != m.windows.sha256.ToLowerInvariant()) throw new InvalidOperationException(Sprache._t("Der Download ist unvollständig oder verändert", "The download is incomplete or altered"));
        ZipFile.ExtractToDirectory(zip, basis); File.Delete(zip);
        var neu = Path.Combine(basis, "TC Marker"); if (!File.Exists(Path.Combine(neu, "TC Marker.exe"))) throw new InvalidOperationException(Sprache._t("Im Download steckt die falsche App", "The download contains the wrong app"));
        return fertig = neu; }

    /// Der Haken «Schreibgeschützt» an einer Datei soll weder Verschieben noch Löschen aufhalten
    static void Frei(string pfad) { if (File.Exists(pfad)) File.SetAttributes(pfad, FileAttributes.Normal); }

    /// Legt alle Dateien aus «von» über «nach». Geht etwas schief, kommt der alte Stand zurück.
    public static void Ersetze(string von, string nach, int versuche = 20) {
        var getan = new List<(string ziel, bool alt)>();
        try {
            foreach (var quelle in Directory.EnumerateFiles(von, "*", SearchOption.AllDirectories)) {
                var ziel = Path.Combine(nach, Path.GetRelativePath(von, quelle)); Directory.CreateDirectory(Path.GetDirectoryName(ziel)!);
                // «weg»: der alte Stand liegt als .alt daneben. Beim zweiten Versuch wird er nicht noch einmal überschrieben.
                bool war = File.Exists(ziel), weg = false;
                try {
                    for (int i = 0; ; i++) try {
                        if (war && !weg) { Frei(ziel); Frei(ziel + ".alt"); File.Move(ziel, ziel + ".alt", true); weg = true; }
                        File.Copy(quelle, ziel, true); break; }
                    // gleich nach dem Beenden hält Windows manche Dateien noch kurz fest
                    catch (Exception x) when (i < versuche && x is IOException or UnauthorizedAccessException) { Thread.Sleep(500); } }
                finally { if (weg || !war) getan.Add((ziel, weg)); } } }
        catch { for (int i = getan.Count - 1; i >= 0; i--) { var (ziel, alt) = getan[i]; try { if (alt && File.Exists(ziel + ".alt")) File.Move(ziel + ".alt", ziel, true); else if (!alt) File.Delete(ziel); } catch (Exception) { } } throw; }
        foreach (var (ziel, alt) in getan) if (alt) try { Frei(ziel + ".alt"); File.Delete(ziel + ".alt"); } catch (Exception) { } }
}
