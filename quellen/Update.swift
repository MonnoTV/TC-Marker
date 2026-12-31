import Cocoa
import CryptoKit

/// Neue Versionen von GitHub: beim Start prüfen, laden, Unterschrift prüfen, App ersetzen und neu starten.
/// Installiert wird nur, was zum öffentlichen Schlüssel hier passt. Wer nur ins Repo schreiben darf, kann also nichts unterschieben.
@MainActor final class Updater: NSObject, URLSessionTaskDelegate {
    static let repo = "MonnoTV/TC-Marker"
    /// Client ID der GitHub App für die Anmeldung. Nicht geheim. Leer heißt: keine Anmeldung möglich.
    static let clientID = ""
    /// Der zweite ist die Reserve für den Fall, dass der erste Schlüssel verloren geht
    static let schluessel = ["MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAErCdSeL+tx4KfZ7egykDO08C19VBqATjoZNntBpi2GA3cEUm1gfYk2f5c7GRV+/Z4EJvlg6gSoejLWRCd2m6TWQ==",
                             "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEs2cMhq2N7ky0+LG97VYm4FdM3s7TzMUvtomHe/6UOIYpggdT+HL0V6zWK3i6zf/Q1UgL3mhczNuIA/kQhqBNmQ=="]

    struct Paket: Decodable { let datei: String; let sha256: String; let groesse: Int }
    struct Manifest: Decodable { let version: String; let mac: Paket; let neu: [String: [String]] }
    struct Zugang: Codable { var token: String; var erneuern: String?; var name: String? }
    struct Fehler: LocalizedError { let errorDescription: String?; init(_ t: String) { errorDescription = t } }

    /// Ereignisse an die Oberfläche (Fortschritt, Anmeldung)
    var melde: (String, [String: Any]) -> Void = { _, _ in }
    private var manifest: Manifest?, paketURL: URL?, fertig: (ordner: URL, app: URL)?, anmeldung: Task<Void, Never>?, laufend: URLSessionDownloadTask?
    private var erneuert: Task<Bool, Never>?, laedt: Task<Void, Error>?

    // Testläufe reden nur mit einem Testserver, außer mit --update-echt
    private static func wert(_ n: String) -> String? { let a = CommandLine.arguments; guard a.contains("--test"), let i = a.firstIndex(of: n), a.count > i + 1 else { return nil }; return a[i + 1] }
    private let testlauf = CommandLine.arguments.contains("--test")
    private var an: Bool { !testlauf || Updater.wert("--update-api") != nil || CommandLine.arguments.contains("--update-echt") }
    private var api: URL { URL(string: Updater.wert("--update-api") ?? "https://api.github.com")! }
    private var seite: URL { URL(string: Updater.wert("--update-web") ?? "https://github.com")! }
    private var clientID: String { Updater.wert("--update-client") ?? Updater.clientID }
    var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    // MARK: Zugang
    private var datei: URL { Ordner.basis.appendingPathComponent(testlauf ? "github-test.json" : "github.json") }
    private var zugang: Zugang? {
        get { if testlauf, let t = ProcessInfo.processInfo.environment["TCM_TOKEN"], !t.isEmpty { return Zugang(token: t) }; return (try? Data(contentsOf: datei)).flatMap { try? JSONDecoder().decode(Zugang.self, from: $0) } }
        set { guard let z = newValue, let d = try? JSONEncoder().encode(z) else { try? FileManager.default.removeItem(at: datei); return }
              // Nur für den eigenen Benutzer lesbar. Kein Schlüsselbund: nach jedem Update würde macOS nach dem Passwort fragen.
              FileManager.default.createFile(atPath: datei.path, contents: d, attributes: [.posixPermissions: 0o600]) } }
    func stand() -> [String: Any] { let z = zugang; return ["angemeldet": z != nil, "name": z?.name ?? "", "moeglich": !clientID.isEmpty] }
    func abmelden() { abbrechen(); zugang = nil }
    func abbrechen() { anmeldung?.cancel(); anmeldung = nil }
    func seiteOeffnen() { if !testlauf { NSWorkspace.shared.open(seite.appendingPathComponent("login/device")) } }

    // MARK: Netz
    /// GitHub leitet Downloads auf einen anderen Server um, dorthin darf der Zugang nicht mit
    nonisolated func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest n: URLRequest, completionHandler h: @escaping (URLRequest?) -> Void) {
        var q = n; if q.url?.host != task.originalRequest?.url?.host { q.setValue(nil, forHTTPHeaderField: "Authorization") }; h(q) }

    private func anfrage(_ u: URL, _ art: String, _ token: String?) -> URLRequest {
        var q = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20); q.setValue(art, forHTTPHeaderField: "Accept"); q.setValue("TC-Marker", forHTTPHeaderField: "User-Agent")
        if let token, u.host == api.host { q.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }; return q }
    private func hole(_ u: URL, _ art: String) async throws -> (Data, Int) {
        let benutzt = zugang?.token
        var (d, r) = try await URLSession.shared.data(for: anfrage(u, art, benutzt), delegate: self)
        if (r as? HTTPURLResponse)?.statusCode == 401, let benutzt {
            await erneuern(statt: benutzt)
            (d, r) = try await URLSession.shared.data(for: anfrage(u, art, zugang?.token), delegate: self) }
        return (d, (r as? HTTPURLResponse)?.statusCode ?? 0) }
    private func inhalt(_ u: URL) async throws -> Data { let (d, c) = try await hole(u, "application/octet-stream"); guard c == 200 else { throw Fehler("GitHub: \(c)") }; return d }
    private func formular(_ pfad: String, _ felder: [String: String]) async throws -> [String: Any] {
        var q = URLRequest(url: seite.appendingPathComponent(pfad), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20); q.httpMethod = "POST"
        q.setValue("application/json", forHTTPHeaderField: "Accept"); q.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type"); q.setValue("TC-Marker", forHTTPHeaderField: "User-Agent")
        var c = URLComponents(); c.queryItems = felder.map { URLQueryItem(name: $0.key, value: $0.value) }; q.httpBody = Data((c.percentEncodedQuery ?? "").utf8)
        let (d, _) = try await URLSession.shared.data(for: q); guard let j = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw Fehler(_t("GitHub antwortet unverständlich", "GitHub sent an unreadable reply")) }; return j }
    /// Nur einer erneuert, die anderen warten. Gelöscht wird der Zugang erst, wenn GitHub ihn ausdrücklich ablehnt, nie bei Netzfehlern.
    private func erneuern(statt alt: String) async {
        if let e = erneuert { _ = await e.value; return }
        guard let z = zugang, z.token == alt else { return }
        guard let e = z.erneuern else { zugang = nil; return }
        let lauf = Task { () -> Bool in
            guard let j = try? await formular("login/oauth/access_token", ["client_id": clientID, "grant_type": "refresh_token", "refresh_token": e]) else { return false }
            if let t = j["access_token"] as? String { zugang = Zugang(token: t, erneuern: j["refresh_token"] as? String, name: z.name); return true }
            if j["error"] != nil { zugang = nil }
            return false }
        erneuert = lauf; _ = await lauf.value; erneuert = nil }

    // MARK: Anmelden (GitHub «device flow»: Code im Browser eingeben)
    func anmelden() async throws -> [String: Any] {
        abbrechen()
        let j = try await formular("login/device/code", ["client_id": clientID])
        guard let geheim = j["device_code"] as? String, let code = j["user_code"] as? String else { throw Fehler(_t("GitHub nimmt die Anmeldung nicht an", "GitHub does not accept the sign-in")) }
        let dauer = (j["expires_in"] as? NSNumber)?.doubleValue ?? 900, start = (j["interval"] as? NSNumber)?.doubleValue ?? 5
        anmeldung = Task { [weak self] in
            var pause = start; let ende = Date().addingTimeInterval(dauer)
            while !Task.isCancelled && Date() < ende {
                try? await Task.sleep(nanoseconds: UInt64(pause * 1e9)); if Task.isCancelled { return }
                guard let self, let r = try? await self.formular("login/oauth/access_token", ["client_id": self.clientID, "device_code": geheim, "grant_type": "urn:ietf:params:oauth:grant-type:device_code"]) else { continue }
                if Task.isCancelled { return }
                if let t = r["access_token"] as? String {
                    var z = Zugang(token: t, erneuern: r["refresh_token"] as? String); self.zugang = z
                    if let (d, c) = try? await self.hole(self.api.appendingPathComponent("user"), "application/vnd.github+json"), c == 200, let u = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { z.name = u["login"] as? String; self.zugang = z }
                    self.melde("github", ["ok": true, "name": z.name ?? ""]); return }
                switch r["error"] as? String {
                case "authorization_pending": break
                case "slow_down": pause += 5
                case "access_denied": self.melde("github", ["ok": false, "text": _t("Auf GitHub abgelehnt", "Denied on GitHub")]); return
                default: self.melde("github", ["ok": false, "text": _t("Die Anmeldung ist abgelaufen, bitte nochmal", "The sign-in expired, please try again")]); return
                }
            }
            if !Task.isCancelled { self?.melde("github", ["ok": false, "text": _t("Die Anmeldung ist abgelaufen, bitte nochmal", "The sign-in expired, please try again")]) }
        }
        return ["code": code]
    }

    // MARK: Prüfen
    func pruefe() async -> [String: Any] {
        guard an else { return ["stand": "aus"] }
        do {
            let (d, c) = try await hole(api.appendingPathComponent("repos/\(Updater.repo)/releases/latest"), "application/vnd.github+json")
            if c == 404 { return ["stand": zugang == nil ? "anmelden" : "keinZugriff", "eigene": version] }
            guard c == 200, let j = try JSONSerialization.jsonObject(with: d) as? [String: Any], let l = j["assets"] as? [[String: Any]] else { throw Fehler("GitHub: \(c)") }
            var teile: [String: URL] = [:]; for a in l { if let n = a["name"] as? String, let s = a["url"] as? String, let u = URL(string: s) { teile[n] = u } }
            guard let mu = teile["update.json"], let su = teile["update.json.sig"] else { return ["stand": "aktuell", "eigene": version] }
            let text = try await inhalt(mu), zeichen = try await inhalt(su)
            let echt = Updater.schluessel.contains { b in guard let k = try? P256.Signing.PublicKey(derRepresentation: Data(base64Encoded: b)!), let s = try? P256.Signing.ECDSASignature(derRepresentation: zeichen) else { return false }; return k.isValidSignature(s, for: text) }
            guard echt else { throw Fehler(_t("Die Unterschrift vom Update stimmt nicht, es wird nicht geladen", "The update signature is wrong, it will not be downloaded")) }
            let m = try JSONDecoder().decode(Manifest.self, from: text)
            guard m.version.compare(version, options: .numeric) == .orderedDescending else { return ["stand": "aktuell", "eigene": version] }
            guard let p = teile[m.mac.datei] else { throw Fehler(_t("Im Release fehlt die Datei für den Mac", "The release has no file for the Mac")) }
            if manifest?.version != m.version { fertig = nil }
            manifest = m; paketURL = p
            return ["stand": "neu", "version": m.version, "eigene": version, "neu": m.neu[sprache] ?? m.neu["de"] ?? [], "groesse": m.mac.groesse]
        } catch let e as URLError { return ["stand": "offline", "eigene": version, "text": e.localizedDescription] }
        catch { return ["stand": "fehler", "eigene": version, "text": error.localizedDescription] }
    }

    // MARK: Laden und einspielen
    private func ziel() throws -> URL {
        let z = Bundle.main.bundleURL
        guard z.pathExtension == "app", !z.path.contains("/AppTranslocation/"), FileManager.default.isWritableFile(atPath: z.deletingLastPathComponent().path) else {
            throw Fehler(_t("Zieh TC Marker zuerst in den Ordner «Programme» und starte ihn von dort", "Move TC Marker into the «Applications» folder first and start it from there")) }
        return z }
    private func lauf(_ programm: String, _ a: [String]) throws { let p = Process(); p.executableURL = URL(fileURLWithPath: programm); p.arguments = a; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw Fehler(_t("Das Update ist beschädigt", "The update is damaged")) } }

    /// Lädt und entpackt, ersetzt noch nichts
    func lade() async throws {
        // Ein zweiter Klick wartet auf den laufenden Download
        if let l = laedt { return try await l.value }
        let l = Task { try await ladeEinmal() }; laedt = l; defer { laedt = nil }
        try await l.value }
    private func ladeEinmal() async throws {
        guard let m = manifest, let u = paketURL else { throw Fehler(_t("Erst nach Updates suchen", "Check for updates first")) }
        let z = try ziel()
        if let f = fertig, FileManager.default.fileExists(atPath: f.app.path) { return }
        var q = anfrage(u, "application/octet-stream", zugang?.token); q.timeoutInterval = 60
        let ordner = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: z, create: true), zip = ordner.appendingPathComponent("update.zip")
        let balken = Task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 200_000_000); if let t = self.laufend { self.melde("update", ["prozent": Int(min(100, Double(t.countOfBytesReceived) * 100 / Double(max(1, m.mac.groesse))))]) } } }
        defer { balken.cancel(); laufend = nil }
        let antwort: Int = try await withCheckedThrowingContinuation { weiter in
            let t = URLSession.shared.downloadTask(with: q) { ort, r, f in
                if let f { weiter.resume(throwing: f); return }
                do { try FileManager.default.moveItem(at: ort!, to: zip); weiter.resume(returning: (r as? HTTPURLResponse)?.statusCode ?? 0) } catch { weiter.resume(throwing: error) } }
            t.delegate = self
            laufend = t
            t.resume() }
        guard antwort == 200 else { throw Fehler("GitHub: \(antwort)") }
        let d = try Data(contentsOf: zip)
        guard d.count == m.mac.groesse, SHA256.hash(data: d).map({ String(format: "%02x", $0) }).joined() == m.mac.sha256.lowercased() else { throw Fehler(_t("Der Download ist unvollständig oder verändert", "The download is incomplete or altered")) }
        try lauf("/usr/bin/ditto", ["-x", "-k", zip.path, ordner.path])
        let neu = ordner.appendingPathComponent("TC Marker.app"), i = NSDictionary(contentsOf: neu.appendingPathComponent("Contents/Info.plist"))
        guard i?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier, i?["CFBundleShortVersionString"] as? String == m.version else { throw Fehler(_t("Im Download steckt die falsche App", "The download contains the wrong app")) }
        let s = ProcessInfo.processInfo.operatingSystemVersion
        if let min = i?["LSMinimumSystemVersion"] as? String, min.compare("\(s.majorVersion).\(s.minorVersion).\(s.patchVersion)", options: .numeric) == .orderedDescending { throw Fehler(_t("Diese Version braucht macOS \(min) oder neuer, die alte bleibt", "This version needs macOS \(min) or newer, the old one stays")) }
        try lauf("/usr/bin/codesign", ["--verify", "--strict", neu.path])
        fertig = (ordner, neu)
    }
    /// Ersetzt die App und startet sie neu, sobald diese beendet ist
    func einspielen() throws {
        guard let f = fertig else { throw Fehler(_t("Erst laden", "Download first")) }
        let z = try ziel()
        _ = try FileManager.default.replaceItemAt(z, withItemAt: f.app)
        fertig = nil; try? FileManager.default.removeItem(at: f.ordner)
        var args: [String] = []
        if let s = Updater.wert("--nach-update"), let i = CommandLine.arguments.firstIndex(of: "--test") { args = ["--args", "--test", s, CommandLine.arguments[i + 2]] }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "i=0; while kill -0 \"$1\" 2>/dev/null && [ $i -lt 150 ]; do sleep 0.2; i=$((i+1)); done; app=\"$2\"; shift 2; exec /usr/bin/open -n \"$app\" \"$@\"", "sh", String(ProcessInfo.processInfo.processIdentifier), z.path] + args
        try p.run()
    }
}
