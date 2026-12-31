import Foundation
import CoreAudio
import AudioToolbox
import os

/// Spielt alle Stems samplegenau zusammen ab und schreibt LTC auf einen eigenen Kanal.
final class Ausgabe {
    struct Spur { let stem: Unmanaged<Stem>; var gain: Float; var ziel: Float }
    private var einheit: AudioUnit?; var offen: Bool { einheit != nil }
    private let sperre = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    private var spuren = UnsafeMutablePointer<Spur>.allocate(capacity: 256), anzahl = 0
    private(set) var stems: [Stem] = []
    private(set) var rate = 44100.0, kanaele = 2, geraet = "", latenz = 0.0
    private var pos = 0, spielt = false, stoppt = false, gesamt: Float = 0
    var laenge = 0
    private var uhrPos = 0, uhrHost: UInt64 = 0
    // Vorgemerkter Sprung (Marker Mode): läuft samplegenau im Audio-Thread. Bis er hörbar ist, gilt noch die alte Uhr.
    private var sprungBei = Int.max, sprungNach = 0, blende = Int.min, altPos = 0, altHost: UInt64 = 0, altBis: UInt64 = 0
    private var letztBei = 0, letztNach = 0, umlenken = false, dannBei = Int.max, dannNach = 0
    // Einstellungen
    var musikKanal = 0, ltcKanal = 1, ltcAn = false, ltcPegel: Float = 0.35, fps = 30, versatz = 0.0, lautstaerke: Float = 1
    /// LTC rein auf LTC raus: Dann kommt der Timecode vom Eingang statt vom Song, auch im Stand
    var ltcLink = false, ltcQuelle: () -> Weitergabe.Quelle? = { nil }; private var weiter = Weitergabe()
    private var ltcFrame = Int.min, ltcPuffer = UnsafeMutablePointer<Float>.allocate(capacity: 160)
    private var l = UnsafeMutablePointer<Float>.allocate(capacity: 8192), r = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
    private var lader: DispatchSourceTimer?
    var meldung: (String) -> Void = { _ in }

    init() {
        sperre.initialize(to: os_unfair_lock())
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "vorladen", qos: .userInitiated)); t.schedule(deadline: .now(), repeating: 0.5)
        t.setEventHandler { [weak self] in self?.vorladen() }; t.resume(); lader = t
    }
    private func mit<T>(_ f: () -> T) -> T { os_unfair_lock_lock(sperre); defer { os_unfair_lock_unlock(sperre) }; return f() }
    private func vorladen(_ von: Int? = nil) { let (s, p, an) = mit { (stems, pos, spielt) }; guard an || von != nil else { return }; for x in s { x.vorladen(ab: von ?? p, anzahl: Int(rate * 4)) } }

    func setze(stems neu: [Stem], gains: [Float], rate r: Double, stumm: Bool = false) {
        let n = min(256, neu.count), feld = UnsafeMutablePointer<Spur>.allocate(capacity: 256)
        for i in 0..<n { feld[i] = Spur(stem: Unmanaged.passUnretained(neu[i]), gain: gains[i], ziel: gains[i]) }
        let alt = stems, altFeld = spuren
        mit { spuren = feld; anzahl = n; stems = neu; laenge = neu.map { $0.aus }.max() ?? 0; spielt = false; stoppt = false; pos = 0; gesamt = 0; sprungBei = .max; dannBei = .max; umlenken = false; blende = .min; altHost = 0 }
        altFeld.deallocate(); _ = alt.count
        if r != rate || einheit == nil { rate = r; if !stumm { oeffne(geraet) } }
    }
    func gains(_ g: [Float]) { mit { for i in 0..<min(anzahl, g.count) { spuren[i].ziel = g[i] } } }

    /// Tracks verschieben und schneiden, auch im Lauf. `alle` sind die Stems des Songs, `lage` je Stem [ab, von, bis]
    func lege(_ alle: [Stem?], _ lage: [[Double]]) { mit { for (i, s) in alle.enumerated() where i < lage.count && lage[i].count == 3 { s?.lege(lage[i][0], lage[i][1], lage[i][2]) }; laenge = stems.map { $0.aus }.max() ?? 0 }; let p = mit { pos }; vorladen(p) }

    func start(_ sek: Double) { let p = Int(sek * rate); vorladen(p); mit { pos = p; spielt = true; stoppt = false; uhrHost = 0; sprungBei = .max; dannBei = .max; umlenken = false; blende = .min; altHost = 0 }; if let e = einheit { AudioOutputUnitStart(e) } else { oeffne(geraet) } }
    func stop() { mit { sprungBei = .max; dannBei = .max; umlenken = false; if spielt { stoppt = true } } }
    /// Im Lauf bei `bei` nach `nach` springen (Songzeit in Sekunden). Ohne `bei`: vorgemerkten Sprung vergessen.
    /// `von` ist die Stelle, an der die Oberfläche gerade steht. Kurz vor der Eins ist der Ton schon gesprungen, zu hören ist aber noch die alte Stelle:
    /// Dann lenkt der Ton sofort um, im Takt, und auf Wunsch ganz zurück.
    func springe(_ bei: Double?, _ nach: Double = 0, von: Double) {
        let b = bei.map { Int(($0 * rate).rounded()) }, z = Int((nach * rate).rounded()); if b != nil { vorladen(z) }
        let jetzt = mach_absolute_time(), l = MTC.host(latenz)
        mit { if !spielt || stoppt { return }; dannBei = .max
            func hier(_ p: Int, _ h: UInt64) -> Double { Double(p) / rate + MTC.sek(jetzt) - MTC.sek(h + l) }
            guard altHost != 0, jetzt < altBis + l + MTC.host(0.1), abs(von - hier(altPos, altHost)) < abs(von - hier(uhrPos, uhrHost)) else { if let b { sprungBei = b; sprungNach = z } else { sprungBei = .max }; return }
            let alt = letztBei + pos - letztNach; umlenken = true; sprungBei = pos
            if let b, b <= alt { sprungNach = z + alt - b } else { sprungNach = alt; if let b { dannBei = b; dannNach = z } } } }
    /// Aktuell hörbare Songzeit.
    func zeit() -> (zeit: Double, host: UInt64, spielt: Bool) {
        let jetzt = mach_absolute_time(), l = MTC.host(latenz)
        let (p, h, s) = mit { altHost != 0 && jetzt < altBis + l ? (altPos, altHost, spielt && !stoppt) : (uhrPos, uhrHost, spielt && !stoppt) }
        if h == 0 { return (Double(mit { pos }) / rate, mach_absolute_time(), s) }
        return (Double(p) / rate, h + l, s)
    }

    // MARK: Geräte
    struct Geraet { var id: AudioDeviceID; var uid: String; var name: String; var kanaele: Int }
    static func prop(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ sc: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress { AudioObjectPropertyAddress(mSelector: s, mScope: sc, mElement: kAudioObjectPropertyElementMain) }
    static func text(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> String { var a = prop(o, s), v: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size); return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? (v?.takeRetainedValue() as String? ?? "") : "" }
    static func zahl(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ sc: AudioObjectPropertyScope) -> UInt32 { var a = prop(o, s, sc), v: UInt32 = 0, n: UInt32 = 4; AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v); return v }
    static func geraete(_ seite: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> [Geraet] {
        let sys = AudioObjectID(kAudioObjectSystemObject); var a = prop(sys, kAudioHardwarePropertyDevices), n: UInt32 = 0
        AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &n); var ids = [AudioDeviceID](repeating: 0, count: Int(n) / 4); AudioObjectGetPropertyData(sys, &a, 0, nil, &n, &ids)
        return ids.compactMap { d in
            var b = prop(d, kAudioDevicePropertyStreamConfiguration, seite), g: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(d, &b, 0, nil, &g) == noErr, g > 0 else { return nil }
            let m = UnsafeMutableRawPointer.allocate(byteCount: Int(g), alignment: 16); defer { m.deallocate() }
            guard AudioObjectGetPropertyData(d, &b, 0, nil, &g, m) == noErr else { return nil }
            let k = UnsafeMutableAudioBufferListPointer(m.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + Int($1.mNumberChannels) }
            return k == 0 ? nil : Geraet(id: d, uid: text(d, kAudioDevicePropertyDeviceUID), name: text(d, kAudioObjectPropertyName), kanaele: k)
        }
    }
    static func standard() -> AudioDeviceID { let sys = AudioObjectID(kAudioObjectSystemObject); var a = prop(sys, kAudioHardwarePropertyDefaultOutputDevice), d: AudioDeviceID = 0, n: UInt32 = 4; AudioObjectGetPropertyData(sys, &a, 0, nil, &n, &d); return d }

    private var offenID: AudioDeviceID = 0, versucht: [String] = [], stdVersucht: AudioDeviceID = 0, totSeit = 0.0
    /// Läuft alle zwei Sekunden: Gerät abgezogen, gewünschtes wieder da oder Systemausgabe gewechselt, dann neu öffnen
    func pruefe() {
        if einheit == nil { if ltcLink || mit({ spielt }) { let l = Self.geraete().map { $0.uid }; if l != versucht, !l.isEmpty { oeffne(geraet) } }; return }
        if Self.zahl(offenID, kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal) == 0 { let t = MTC.sek(mach_absolute_time()); if t - totSeit > 10 || Self.geraete().map({ $0.uid }) != versucht { totSeit = t; oeffne(geraet) }; return }
        if geraet.isEmpty { let s = Self.standard(); if s != 0, s != offenID, s != stdVersucht { oeffne("") } }
        else if Self.text(offenID, kAudioDevicePropertyDeviceUID) != geraet { let l = Self.geraete().map { $0.uid }; if l != versucht, l.contains(geraet) { oeffne(geraet) } } }
    func oeffne(_ uid: String) {
        if let e = einheit { AudioOutputUnitStop(e); AudioUnitUninitialize(e); AudioComponentInstanceDispose(e); einheit = nil }
        geraet = uid; offenID = 0; let alle = Self.geraete(); versucht = alle.map { $0.uid }; let std = Self.standard(); stdVersucht = std
        guard let g = alle.first(where: { $0.uid == uid }) ?? alle.first(where: { $0.id == std }) ?? alle.first else { meldung(_t("Kein Audio-Ausgang gefunden", "No audio output found")); return }
        if !uid.isEmpty && g.uid != uid { meldung(_t("Audio-Gerät nicht angeschlossen, nutze \(g.name)", "Audio device not connected, using \(g.name)")) }
        var d = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0), e: AudioUnit?
        guard let c = AudioComponentFindNext(nil, &d), AudioComponentInstanceNew(c, &e) == noErr, let e else { meldung(_t("Audio-Ausgang lässt sich nicht öffnen", "Cannot open the audio output")); return }
        var id = g.id; AudioUnitSetProperty(e, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id, 4)
        kanaele = min(64, g.kanaele)
        var f = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(kanaele), mBitsPerChannel: 32, mReserved: 0)
        var ok = AudioUnitSetProperty(e, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &f, UInt32(MemoryLayout.size(ofValue: f)))
        var cb = AURenderCallbackStruct(inputProc: { ref, _, zeit, _, n, daten in Unmanaged<Ausgabe>.fromOpaque(ref).takeUnretainedValue().rendere(Int(n), zeit.pointee.mHostTime, daten!); return noErr }, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        AudioUnitSetProperty(e, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, UInt32(MemoryLayout.size(ofValue: cb)))
        var mx: UInt32 = 8192; AudioUnitSetProperty(e, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &mx, 4)
        if ok == noErr { ok = AudioUnitInitialize(e) }
        guard ok == noErr else { AudioComponentInstanceDispose(e); meldung(_t("\(g.name) nimmt das Format nicht an (Fehler \(ok))", "\(g.name) does not accept the format (error \(ok))")); return }
        var ra = 0.0; var a = Self.prop(g.id, kAudioDevicePropertyNominalSampleRate), rn: UInt32 = 8; AudioObjectGetPropertyData(g.id, &a, 0, nil, &rn, &ra)
        latenz = Double(Self.zahl(g.id, kAudioDevicePropertyLatency, kAudioDevicePropertyScopeOutput) + Self.zahl(g.id, kAudioDevicePropertySafetyOffset, kAudioDevicePropertyScopeOutput)) / max(ra, 1)
        einheit = e; offenID = g.id; AudioOutputUnitStart(e)
    }

    func rendere(_ n: Int, _ host: UInt64, _ abl: UnsafeMutablePointer<AudioBufferList>) {
        let aus = UnsafeMutableAudioBufferListPointer(abl)
        for b in aus { memset(b.mData, 0, Int(b.mDataByteSize)) }
        if n > 8192 { return }
        os_unfair_lock_lock(sperre); defer { os_unfair_lock_unlock(sperre) }
        var o = 0
        while o < n && spielt {
            var m = n - o; let h = o == 0 ? host : host + MTC.host(Double(o) / rate)
            if sprungBei != .max && !stoppt { let d = sprungBei - pos
                if d <= 0 { letztBei = umlenken ? letztBei + pos - letztNach : pos; if !umlenken { altPos = uhrPos; altHost = uhrHost }; altBis = h; blende = pos; pos = sprungNach - d; letztNach = pos; umlenken = false; sprungBei = dannBei; sprungNach = dannNach; dannBei = .max; continue } else if d < m { m = d } }
            stueck(o, m, h, aus); o += m
        }
        if ltcLink { reicheDurch(n, MTC.sek(host) + latenz, aus) } else { weiter.nimm(nil, jetzt: 0) }
    }
    private func reicheDurch(_ n: Int, _ t: Double, _ aus: UnsafeMutableAudioBufferListPointer) {
        let k = ltcKanal; weiter.nimm(ltcQuelle(), jetzt: min(t, MTC.sek(mach_absolute_time()))) // Ob noch Signal da ist, zählt jetzt, nicht erst wenn der Puffer zu hören ist
        guard weiter.an, k >= 0, k < aus.count, let c = aus[k].mData?.assumingMemoryBound(to: Float.self) else { return }; ltcFrame = .min
        for i in 0..<n { let s = weiter.stelle(t + Double(i) / rate), fr = Int(s.rounded(.down)); if fr != ltcFrame { ltcFrame = fr; schreibeLtc(weiter.frame(fr)) }; c[i] = ltcPuffer[max(0, min(159, Int((s - Double(fr)) * 160)))] * ltcPegel }; ltcFrame = .min
    }
    func durchreicheTest(_ q: Weitergabe.Quelle?, _ t: Double, rate r: Double) -> Float { if r != rate { rate = r }; weiter.nimm(q, jetzt: t); if !weiter.an { return 0 }; let s = weiter.stelle(t), fr = Int(s.rounded(.down)); if fr != ltcFrame { ltcFrame = fr; schreibeLtc(weiter.frame(fr)) }; return ltcPuffer[max(0, min(159, Int((s - Double(fr)) * 160)))] * 0.35 }
    /// Mischt n Frames ab pos und schreibt sie ab Stelle o in den Ausgang. Läuft unter der Sperre.
    private func stueck(_ o: Int, _ n: Int, _ host: UInt64, _ aus: UnsafeMutableAudioBufferListPointer) {
        uhrPos = pos; uhrHost = host
        memset(l, 0, n * 4); memset(r, 0, n * 4)
        for i in 0..<anzahl { let z = spuren[i].ziel; spuren[i].stem._withUnsafeGuaranteedRef { $0.mische(ab: pos, anzahl: n, l: l, r: r, g0: spuren[i].gain, g1: z) }; spuren[i].gain = z }
        // Nach einem Sprung klingt die alte Stelle 5 ms aus, sonst knackt es
        if blende != .min { let m = min(n, Int(rate * 0.005)); for i in 0..<anzahl { spuren[i].stem._withUnsafeGuaranteedRef { $0.mische(ab: blende, anzahl: m, l: l, r: r, g0: spuren[i].gain, g1: 0) } }; blende = .min }
        let ziel: Float = stoppt ? 0 : lautstaerke, dg = (ziel - gesamt) / Float(n), k = aus.count
        func buf(_ i: Int) -> UnsafeMutablePointer<Float>? { i >= 0 && i < k ? (aus[i].mData?.assumingMemoryBound(to: Float.self)).map { $0 + o } : nil }
        // Liegt LTC auf einem der Musikkanäle, kommt die Musik mono auf den anderen.
        let a = buf(musikKanal), b = buf(musikKanal + 1), lt = ltcAn || ltcLink ? ltcKanal : -1
        let monoAufA = lt == musikKanal + 1, monoAufB = lt == musikKanal
        for i in 0..<n { let g = gesamt + dg * Float(i), x = l[i] * g, y = r[i] * g
            if monoAufA { a?[i] = max(-1, min(1, (x + y) * 0.5)) } else if monoAufB { b?[i] = max(-1, min(1, (x + y) * 0.5)) } else { a?[i] = max(-1, min(1, x)); b?[i] = max(-1, min(1, y)) } }
        gesamt = ziel
        if ltcAn, !ltcLink, !stoppt, let c = buf(ltcKanal) {
            for i in 0..<n { let hb = (Double(pos + i) / rate + versatz) * Double(fps) * 160, fr = Int((hb / 160).rounded(.down))
                if fr != ltcFrame { ltcFrame = fr; schreibeLtc(fr) }
                c[i] = ltcPuffer[max(0, min(159, Int(hb - Double(fr) * 160)))] * ltcPegel } }
        pos += n
        if stoppt { spielt = false; stoppt = false } else if laenge > 0 && pos >= laenge { spielt = false; gesamt = 0; pos = laenge }
    }
    /// Wie LTC.pegel, ohne Speicheranforderung im Audio-Thread.
    private func schreibeLtc(_ f: Int) {
        let tag = 86400 * fps, n = ((f % tag) + tag) % tag, ff = n % fps, s = n / fps % 60, m = n / fps / 60 % 60, h = n / fps / 3600; schreibeLtc(TC(h: h, m: m, s: s, f: ff, fps: fps)) }
    private func schreibeLtc(_ t: TC) { let ff = t.f, s = t.s, m = t.m, h = t.h, fps = t.fps
        var a = UInt64(ff % 10) | UInt64(ff / 10) << 8 | UInt64(s % 10) << 16 | UInt64(s / 10) << 24
        a |= UInt64(m % 10) << 32 | UInt64(m / 10) << 40 | UInt64(h % 10) << 48 | UInt64(h / 10) << 56
        if t.df { a |= 1 << 10 }; let sync: UInt64 = 0xBFFC; if (a.nonzeroBitCount + sync.nonzeroBitCount) & 1 == 1 { a |= 1 << UInt64(fps == 25 ? 59 : 27) }
        var p: Float = 1
        for i in 0..<80 { p = -p; ltcPuffer[i * 2] = p; let eins = i < 64 ? (a >> UInt64(i)) & 1 == 1 : (sync >> UInt64(i - 64)) & 1 == 1; if eins { p = -p }; ltcPuffer[i * 2 + 1] = p }
    }
    // für den Selbsttest
    func ltcWert(_ t: TC, _ ph: Double) -> Float { schreibeLtc(t); return ltcPuffer[max(0, min(159, Int(ph * 160)))] }
    func startOhneGeraet(_ p: Int) { pos = p; spielt = true }
    func testPuffer(_ f: Int) -> [Float] { schreibeLtc(f); return (0..<160).map { ltcPuffer[$0] } }
}
