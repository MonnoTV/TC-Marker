import AVFoundation
import Cocoa

/// Spielt das Video zum Song, stumm und an der Song-Uhr geführt. Für das Videofenster und für NDI je ein eigener Spieler.
final class VideoSpieler {
    let player = AVPlayer(); private(set) var pfad = "", groesse = CGSize.zero, fps = 25.0, dauer = 0.0, bereit = false, fehler = ""
    private(set) var output: AVPlayerItemVideoOutput?; var vorlauf = 0.0, geladen: (() -> Void)?
    private var springt = false, ziel = -1.0, zuletzt = 0.0, bildAttr: ((CGSize) -> [String: Any])?, lauf = 0
    init(bilder: ((CGSize) -> [String: Any])? = nil) { bildAttr = bilder; player.isMuted = true; player.automaticallyWaitsToMinimizeStalling = false; player.actionAtItemEnd = .pause; player.preventsDisplaySleepDuringVideoPlayback = false }

    func lade(_ p: String, neu: Bool = false) {
        if p == pfad && !neu { return }
        pfad = p; bereit = false; groesse = .zero; fehler = p.isEmpty || FileManager.default.fileExists(atPath: p) ? "" : _t("die Videodatei fehlt", "the video file is missing"); output = nil; springt = false; ziel = -1; lauf += 1; player.replaceCurrentItem(with: nil); if p.isEmpty { groesse = .zero; geladen?(); return }
        let ich = lauf, asset = AVURLAsset(url: URL(fileURLWithPath: p))
        Task { @MainActor in
            do {
                guard let v = try await asset.loadTracks(withMediaType: .video).first else { throw Fehler(_t("Darin ist kein Bild", "It contains no picture")) }
                let (g, t, r) = try await v.load(.naturalSize, .preferredTransform, .nominalFrameRate), d = try await asset.load(.duration); guard ich == self.lauf else { return }
                let s = g.applying(t); self.groesse = CGSize(width: abs(s.width), height: abs(s.height)); self.fps = r > 0 ? Double(r) : 25; self.dauer = d.seconds
                let item = AVPlayerItem(asset: asset); item.audioTimePitchAlgorithm = .varispeed
                if let a = self.bildAttr { let o = AVPlayerItemVideoOutput(pixelBufferAttributes: a(self.groesse)); o.suppressesPlayerRendering = true; item.add(o); self.output = o }
                self.player.replaceCurrentItem(with: item); for x in item.tracks where x.assetTrack?.mediaType == .audio { x.isEnabled = false }
                self.bereit = true; self.geladen?()
            } catch { if ich == self.lauf { if self.fehler.isEmpty { self.fehler = _t("das Bild im Video lässt sich nicht lesen", "the picture of the video cannot be read") }; self.geladen?() } }
        }
    }
    func drin(_ z: Double) -> Bool { bereit && z > -0.02 && z < dauer + 0.05 }

    /// z: Soll-Zeit im Video zum Host-Zeitpunkt host (Sekunden)
    func fuehre(_ z0: Double, host: Double, laeuft: Bool) {
        guard bereit, let item = player.currentItem, item.status == .readyToPlay else { return }
        for x in item.tracks where x.isEnabled && x.assetTrack?.mediaType == .audio { x.isEnabled = false }
        let z = z0 + (laeuft ? vorlauf : 0)
        if !laeuft || z < 0 || z >= dauer { if player.rate != 0 { player.rate = 0 }; springe(max(0, min(max(0, dauer - 0.5 / fps), z))); return }
        if springt { return }
        let jetzt = CACurrentMediaTime(), soll = z + jetzt - host, ist = player.currentTime().seconds
        if player.rate == 0 { // erst an die Stelle, dann mit fester Startzeit los
            if abs(ist - soll) > 0.6 { springe(soll + 0.12); return }
            los(z, host)
        } else if abs(ist - soll) > 0.5 { player.rate = 0; springe(soll + 0.15) }
        else if abs(ist - soll) > 0.02, jetzt - zuletzt > 0.7 { los(z, host) }
    }
    private func los(_ z: Double, _ host: Double) { player.cancelPendingPrerolls(); zuletzt = CACurrentMediaTime(); ziel = -1; let t = zuletzt + 0.05
        player.setRate(1, time: CMTime(seconds: z + t - host, preferredTimescale: 90000), atHostTime: CMTime(seconds: t, preferredTimescale: 1_000_000_000)) }
    private func springe(_ z: Double) {
        if springt || abs(z - ziel) < 0.4 / fps && abs(player.currentTime().seconds - z) < 1 / fps + 0.01 { return }
        springt = true; ziel = z; let ich = lauf
        player.seek(to: CMTime(seconds: z, preferredTimescale: 90000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in DispatchQueue.main.async { guard let self, self.lauf == ich else { return }; self.springt = false; if self.player.rate == 0, self.player.status == .readyToPlay { self.player.preroll(atRate: 1) { _ in } } } }
    }
}

/// Ansicht im Videofenster: Bild in voller Auflösung, Doppelklick für Vollbild
final class VideoAnsicht: NSView {
    let ebene = AVPlayerLayer()
    init(_ p: AVPlayer) { super.init(frame: .zero); wantsLayer = true; layer = CALayer(); layer!.backgroundColor = .black; ebene.player = p; ebene.videoGravity = .resizeAspect; layer!.addSublayer(ebene) }
    required init?(coder: NSCoder) { nil }
    override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); ebene.frame = bounds; ebene.contentsScale = window?.backingScaleFactor ?? 2; CATransaction.commit() }
    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { window?.toggleFullScreen(nil) } else { window?.performDrag(with: e) } }
}
