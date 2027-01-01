import Foundation
import SystemConfiguration

/// Fernsteuerung per OSC über UDP, für Companion und andere Programme. Ab Werk aus.
/// Befehle kommen als /tcmarker/…, wer «/tcmarker/subscribe» schickt, bekommt den Stand zurück.
final class Fern {
    var befehl: (String, [Any]) -> Void = { _, _ in }
    private struct Hoerer { var adresse: sockaddr_in; var ip: String; var zuletzt: Date; var alles: Bool }
    private let q = DispatchQueue(label: "fern", qos: .userInitiated)
    private var fd: Int32 = -1, leser: DispatchSourceRead?, hoerer: [String: Hoerer] = [:], stand: [String: Data] = [:]
    private var art = "aus", netz = "", port = 9010, erlaubt: Set<String> = [], gebunden = "", fehler = ""
    private var zu: DispatchSemaphore?
    var an: Bool { q.sync { fd >= 0 } }

    /// Netzwerke mit IPv4: Name (en0), Adresse, Klartext (Wi-Fi)
    static func netze() -> [(name: String, ip: String, titel: String)] {
        var titel: [String: String] = [:]
        for i in SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? [] { if let n = SCNetworkInterfaceGetBSDName(i) as String?, let t = SCNetworkInterfaceGetLocalizedDisplayName(i) as String? { titel[n] = t } }
        var aus: [(String, String, String)] = [], l: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&l) == 0 else { return [] }; defer { freeifaddrs(l) }
        var p = l
        while let e = p { p = e.pointee.ifa_next
            guard let a = e.pointee.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET), e.pointee.ifa_flags & UInt32(IFF_UP) != 0, e.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var h = [CChar](repeating: 0, count: Int(NI_MAXHOST)); getnameinfo(a, socklen_t(a.pointee.sa_len), &h, socklen_t(h.count), nil, 0, NI_NUMERICHOST)
            let n = String(cString: e.pointee.ifa_name); aus.append((n, String(cString: h), titel[n] ?? n)) }
        return aus
    }

    func stelle(art a: String, netz n: String, port p: Int, nur: String) {
        let neu: Bool = q.sync {
            let p = (1024...65535).contains(p) ? p : 9010
            erlaubt = Set(nur.split(whereSeparator: { ",; ".contains($0) }).map(String.init))
            if a == art && n == netz && p == port && fd >= 0 { return false }
            art = a; netz = n; port = p; return true
        }
        if neu { neuOeffnen() }
    }
    /// Nur vom Hauptthread: erst schließen und warten, bis der Port frei ist, dann neu binden
    private func neuOeffnen() {
        let warten: DispatchSemaphore? = q.sync { schliesse() }
        warten?.wait()
        q.sync { oeffne() }
    }
    /// Läuft alle zwei Sekunden: hat sich die Adresse vom gewählten Netzwerk geändert, oder war es weg
    func pruefe() {
        let neu: Bool = q.sync { art != "aus" && (fd < 0 || art == "netz" && !netz.isEmpty && Fern.netze().first(where: { $0.name == netz })?.ip != gebunden) }
        if neu { neuOeffnen() }
    }
    private func schliesse() -> DispatchSemaphore? { let w = zu; zu = nil; leser?.cancel(); leser = nil; fd = -1; hoerer = [:]; stand = [:]; gebunden = ""; return w }
    private func oeffne() {
        fehler = ""; guard art == "lokal" || art == "netz" else { return }
        var ip = "0.0.0.0"
        if art == "lokal" { ip = "127.0.0.1" } else if !netz.isEmpty {
            guard let n = Fern.netze().first(where: { $0.name == netz }) else { fehler = _t("Das gewählte Netzwerk \(netz) ist gerade nicht da", "The selected network \(netz) is not available right now"); return }
            ip = n.ip }
        let s = socket(AF_INET, SOCK_DGRAM, 0); guard s >= 0 else { fehler = String(cString: strerror(errno)); return }
        var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = UInt16(port).bigEndian; a.sin_addr.s_addr = inet_addr(ip)
        // Die onPC auf demselben Rechner belegt den Port ihrer OSC-Zeile für alle Adressen. Auf 127.0.0.1 geht es so trotzdem.
        if art == "lokal" { var ja: Int32 = 1; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &ja, socklen_t(MemoryLayout<Int32>.size)) }
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard ok == 0 else { fehler = errno == EADDRINUSE ? _t("Port \(port) ist schon belegt, bitte einen anderen wählen", "Port \(port) is already in use, please choose another one") : String(cString: strerror(errno)); close(s); return }
        _ = fcntl(s, F_SETFL, O_NONBLOCK)
        let l = DispatchSource.makeReadSource(fileDescriptor: s, queue: q); l.setEventHandler { [weak self] in self?.lies(s) }; let w = DispatchSemaphore(value: 0); l.setCancelHandler { close(s); w.signal() }; l.resume()
        fd = s; leser = l; zu = w; gebunden = ip
    }
    func status() -> [String: Any] {
        let netze = Fern.netze()
        return q.sync {
            alt()
            let ips = art == "lokal" ? ["127.0.0.1"] : netz.isEmpty ? netze.map { $0.ip } : netze.filter { $0.name == netz }.map { $0.ip }
            return ["an": fd >= 0, "fehler": fehler, "ips": ips, "port": port, "hoerer": hoerer.values.map { $0.ip }.sorted(),
                    "netze": netze.map { ["name": $0.name, "ip": $0.ip, "titel": $0.titel] }] }
    }

    private func alt() { let grenze = Date().addingTimeInterval(-10); hoerer = hoerer.filter { $0.value.zuletzt > grenze } }
    private func lies(_ s: Int32) {
        var puffer = [UInt8](repeating: 0, count: 4096)
        for _ in 0..<200 {
            var von = sockaddr_in(), laenge = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &von) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(s, &puffer, puffer.count, 0, $0, &laenge) } }
            if n <= 0 { return }
            var h = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN)); var adr = von.sin_addr; inet_ntop(AF_INET, &adr, &h, socklen_t(h.count)); let ip = String(cString: h)
            if !erlaubt.isEmpty && ip != "127.0.0.1" && ip != gebunden && !erlaubt.contains(ip) { continue }
            for (a, v) in Fern.entpacke(Array(puffer[0..<n])) { verteile(a, v, von, ip) }
        }
    }
    private func verteile(_ adresse: String, _ v: [Any], _ von: sockaddr_in, _ ip: String) {
        if let m = Fern.pultSequence(adresse, v.count > 2 ? v[2] as? String : nil) { if v.count > 2, v[0] is String, let an = v[1] as? Int, an > 0, v[2] is String { befehl("ma3", [m.0, m.1] + v.prefix(3) + [m.2 ? 1 : 0]) }; return }
        guard adresse.hasPrefix("/tcmarker/") else { return }; let a = String(adresse.dropFirst(10))
        if a == "subscribe" || a == "unsubscribe" {
            var ziel = von; if let p = v.first as? Int, (1...65535).contains(p) { ziel.sin_port = UInt16(p).bigEndian }
            let k = "\(ip):\(UInt16(bigEndian: ziel.sin_port))"
            if a == "unsubscribe" { hoerer[k] = nil; return }
            alt(); if hoerer[k] != nil || hoerer.count < 16 { hoerer[k] = Hoerer(adresse: ziel, ip: ip, zuletzt: Date(), alles: true) }
        } else { befehl(a, v) }
    }
    /// Der Stand aus der Oberfläche: Geändertes an alle, nach jedem «subscribe» einmal alles
    func sende(_ neu: [String: Any]) {
        q.async { [self] in
            alt(); guard fd >= 0, !hoerer.isEmpty else { stand = [:]; return }
            var anders: [Data] = []
            for (k, w) in neu { let d = Fern.packe("/tcmarker/" + k, w as? [Any] ?? [w]); if stand[k] != d { stand[k] = d; anders.append(d) } }
            for (k, h) in hoerer {
                var z = h.adresse
                for d in h.alles ? Array(stand.values) : anders { d.withUnsafeBytes { b in _ = withUnsafePointer(to: &z) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, b.baseAddress, b.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } } }
                hoerer[k]?.alles = false
            }
        }
    }

    /// Meldung der grandMA3, dass eine Sequence bedient wurde: /13.13.<Datapool>.6.<Sequence>, davor kann ein Prefix stehen
    static func pultSequence(_ adresse: String, _ text: String? = nil) -> (Int, Int, Bool)? {
        let t = (adresse.split(separator: "/").last ?? "").split(separator: "."); guard t.count == 5, t[0] == t[1], Int(t[0]) != nil, Int(t[3]) != nil, let p = Int(t[2]), let s = Int(t[4]) else { return nil }
        if t[0] == "13", t[3] == "6" { return (p, s, text?.range(of: ";[0-9]", options: .regularExpression) != nil) }
        // Die Zahlen sind Plätze im Objektbaum und verschieben sich je Version. Mit «Name;Nummer» ist es auf jeden Fall eine Sequence.
        return t[0] == "14" && t[3] == "7" || text?.range(of: ";[0-9]", options: .regularExpression) != nil ? (p, s, true) : nil
    }

    // MARK: OSC
    static func packe(_ adresse: String, _ args: [Any]) -> Data {
        func text(_ t: String) -> Data { var d = Data(t.utf8.filter { $0 != 0 }); repeat { d.append(0) } while d.count % 4 != 0; return d }
        func zahl(_ z: UInt32) -> Data { var b = z.bigEndian; return Data(bytes: &b, count: 4) }
        var art = ",", daten = Data()
        for a in args {
            if let t = a as? String { art += "s"; daten.append(text(t)) }
            else if let n = a as? NSNumber { let w = n.doubleValue; if w == w.rounded() && abs(w) < 2e9 { art += "i"; daten.append(zahl(UInt32(bitPattern: Int32(w)))) } else { art += "f"; daten.append(zahl(Float(w).bitPattern)) } }
        }
        var d = text(adresse); d.append(text(art)); d.append(daten); return d
    }
    /// Eine Nachricht oder ein Bundle
    static func entpacke(_ b: [UInt8], tiefe: Int = 0) -> [(String, [Any])] {
        var i = 0
        func text() -> String? { guard i < b.count, let e = b[i...].firstIndex(of: 0) else { return nil }; let t = String(decoding: b[i..<e], as: UTF8.self); i = (e + 4) & ~3; return t }
        func zahl() -> UInt32? { guard i + 4 <= b.count else { return nil }; let z = b[i..<i + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }; i += 4; return z }
        guard let a = text() else { return [] }
        if a == "#bundle" {
            var aus: [(String, [Any])] = []; i += 8
            while tiefe < 4, let n = zahl(), n > 0, Int(n) <= b.count - i { aus += entpacke(Array(b[i..<i + Int(n)]), tiefe: tiefe + 1); i += Int(n) }
            return aus
        }
        var v: [Any] = []
        if let arten = text(), arten.hasPrefix(",") {
            for c in arten.dropFirst() {
                if c == "i", let z = zahl() { v.append(Int(Int32(bitPattern: z))) }
                else if c == "f", let z = zahl() { let f = Double(Float(bitPattern: z)); if f.isFinite { v.append(f) } }
                else if c == "s", let t = text() { v.append(t) }
                else if c == "T" { v.append(1) } else if c == "F" { v.append(0) } else { break }
            }
        }
        return [(a, v)]
    }
}
