import Foundation

/// Marker, die schon in den Dateien eines Songs stecken: Cue-Punkte in WAV-Dateien und Reaper-Projekte daneben.
enum MarkerLeser {
    /// Cue-Punkte einer WAV-Datei als (Sekunde, Name). Liest nur die Köpfe der Blöcke, nicht den Ton.
    static func wav(_ pfad: String) -> (punkte: [(Double, String)], dauer: Double) {
        guard let f = FileHandle(forReadingAtPath: pfad) else { return ([], 0) }
        defer { try? f.close() }
        func lies(_ ab: UInt64, _ n: Int) -> [UInt8] { (try? f.seek(toOffset: ab)) == nil ? [] : [UInt8]((try? f.read(upToCount: n)) ?? Data()) }
        func u32(_ d: [UInt8], _ o: Int) -> Int { o + 4 <= d.count ? Int(d[o]) | Int(d[o + 1]) << 8 | Int(d[o + 2]) << 16 | Int(d[o + 3]) << 24 : 0 }
        func id(_ d: [UInt8], _ o: Int) -> String { o + 4 <= d.count ? String(decoding: d[o..<o + 4], as: UTF8.self) : "" }
        let kopf = lies(0, 12), ende = (try? f.seekToEnd()) ?? 0; guard ["RIFF", "RF64"].contains(id(kopf, 0)), id(kopf, 8) == "WAVE" else { return ([], 0) }
        var o: UInt64 = 12, rate = 0, punkte: [(Int, Int)] = [], namen: [Int: String] = [:], ton64: UInt64 = 0, proSek = 0, ton: UInt64 = 0
        while o + 8 <= ende {
            let k = lies(o, 8), art = id(k, 0); var len = UInt64(u32(k, 4)); guard k.count == 8, k[0..<4].allSatisfy({ $0 >= 32 && $0 < 127 }), !(art == "data" && len == 0) else { break }
            if art == "ds64" { let d = lies(o + 8, 16); ton64 = UInt64(u32(d, 8)) | UInt64(u32(d, 12)) << 32 }
            if art == "data", len == 0xFFFFFFFF { if ton64 == 0 || ton64 > ende { break }; len = ton64 }
            if art == "data" { ton = min(len, ende - o - 8) }
            if len <= 4_000_000, ["fmt ", "cue ", "LIST"].contains(art) {
                let d = lies(o + 8, Int(len))
                if art == "fmt " { rate = u32(d, 4); proSek = u32(d, 8) }
                else if art == "cue " { for i in 0..<min(u32(d, 0), max(0, d.count - 4) / 24) { let p = 4 + i * 24; punkte.append((u32(d, p), u32(d, p + 20))) } }
                else if id(d, 0) == "adtl" { var q = 4; while q + 8 <= d.count { let n = u32(d, q + 4); if id(d, q) == "labl", n > 4, q + 8 + n <= d.count { let t = d[(q + 12)..<(q + 8 + n)].prefix { $0 != 0 }
                    namen[u32(d, q + 8)] = String(validatingUTF8: t.map { CChar(bitPattern: $0) } + [0]) ?? String(bytes: t, encoding: .windowsCP1252) ?? "" }; q += 8 + n + (n & 1) } } }
            o += 8 + len + (len & 1) }
        return (rate > 0 ? punkte.map { (Double($0.1) / Double(rate), namen[$0.0] ?? "") } : [], proSek > 0 ? Double(ton) / Double(proSek) : 0) }

    /// Alle Stems eines Songs: gleiche Punkte nur einmal, dazu die Reaper-Projekte im selben Ordner und eins darüber, neueste zuerst.
    static func alle(_ pfade: [String]) -> [String: Any] {
        var aus: [(Double, String)] = [], dauer = 0.0
        for p in pfade where ["wav", "wave"].contains((p as NSString).pathExtension.lowercased()) { let w = wav(p); dauer = max(dauer, w.dauer); for m in w.punkte where !aus.contains(where: { abs($0.0 - m.0) < 0.01 && ($0.1 == m.1 || m.1.isEmpty) }) { aus.removeAll { abs($0.0 - m.0) < 0.01 && $0.1.isEmpty }; aus.append(m) } }
        var rpp: [String] = []; let fm = FileManager.default
        if let p = pfade.first { let o = (p as NSString).deletingLastPathComponent
            for (i, d) in [o, (o as NSString).deletingLastPathComponent].enumerated() { let l = ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter { $0.lowercased().hasSuffix(".rpp") && !$0.hasPrefix(".") }.map { d + "/" + $0 }
                func alter(_ x: String) -> Date { (try? fm.attributesOfItem(atPath: x)[.modificationDate] as? Date) ?? .distantPast }
                rpp += l.sorted { alter($0) > alter($1) }.prefix(i == 0 ? 10 : 20) } }
        return ["wav": aus.sorted { $0.0 < $1.0 }.map { [$0.0, $0.1] as [Any] }, "rpp": rpp, "dauer": dauer, "eigene": pfade.first.map { ($0 as NSString).deletingLastPathComponent } ?? ""] }
}
