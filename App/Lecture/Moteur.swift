import AVKit
import Combine
@preconcurrency import MobileVLCKit
import UIKit

struct Piste: Identifiable, Hashable { let id: Int; let nom: String }

enum EvenementMoteur { case attente, lecture, pause, fin, echec(String?), pistes }

/// Un lecteur vidéo interchangeable : celui d'Apple d'abord, VLC pour tout ce qu'Apple ne sait pas lire.
@MainActor protocol Moteur: AnyObject {
    var vue: UIView { get }
    var evenement: ((EvenementMoteur) -> Void)? { get set }
    var position: Double { get }
    /// Avance d'image en secondes ; nil si le moteur ne la connaît pas.
    var reserve: Double? { get }
    /// Retard de l'image sur le direct, en secondes.
    var retard: Double { get }
    /// Une image est vraiment affichée, pas seulement du son.
    var image: Bool { get }
    /// Lecture commencée, mais image pas encore en mouvement.
    var amorceEnCours: Bool { get }
    var definition: CGSize { get }
    /// Le flux est ouvert et ne contient aucune image lisible : inutile d'attendre plus.
    var sansPisteVideo: Bool { get }
    /// nil en direct.
    var duree: Double? { get }
    var pistesAudio: [Piste] { get }
    var pistesTexte: [Piste] { get }
    var audioChoisi: Int? { get }
    var texteChoisi: Int? { get }
    func ouvrir(_ url: URL, a position: Double)
    func lire()
    func pause()
    func allerA(_ s: Double)
    func choisirAudio(_ id: Int)
    func choisirTexte(_ id: Int?)
    func remplir(_ oui: Bool)
    func vitesse(_ v: Float)
    func fermer()
}

// MARK: Apple

final class VueApple: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var couche: AVPlayerLayer { layer as! AVPlayerLayer }
}

@MainActor final class MoteurApple: Moteur {
    let player = AVPlayer()
    let vueApple = VueApple()
    var vue: UIView { vueApple }
    var evenement: ((EvenementMoteur) -> Void)?
    private var suivi = Set<AnyCancellable>()
    private var groupes: [AVMediaCharacteristic: AVMediaSelectionGroup] = [:]
    private var rythme: Float = 1

    init() {
        vueApple.backgroundColor = .black
        vueApple.couche.player = player
        player.allowsExternalPlayback = true
        player.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak self] s in
            MainActor.assumeIsolated {
                guard let self, self.player.currentItem != nil else { return }
                // Tant que l'image n'avance pas, l'écran reste sur le chargement.
                if self.retenu, s == .playing { return }
                self.evenement?(s == .playing ? .lecture : s == .paused ? .pause : .attente)
            }
        }.store(in: &suivi)
    }
    func ouvrir(_ url: URL, a position: Double) {
        let item = AVPlayerItem(url: url)
        item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self, weak item] s in
            MainActor.assumeIsolated {
                if s == .failed { self?.evenement?(.echec(Self.explication(item?.error))) }
                if s == .readyToPlay, let item { self?.lirePistes(item) }
            }
        }.store(in: &suivi)
        let centre = NotificationCenter.default
        centre.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item).receive(on: DispatchQueue.main).sink { [weak self] n in
            let e = n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            MainActor.assumeIsolated { self?.evenement?(.echec(Self.explication(e))) }
        }.store(in: &suivi)
        centre.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item).receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.evenement?(.fin) }
        }.store(in: &suivi)
        if soigne { amorcer(item) }
        player.replaceCurrentItem(with: item)
        if position > 0 { player.seek(to: CMTime(seconds: position, preferredTimescale: 600)) }
        player.play()
        if rapide { elancer(item) }
    }
    // MARK: démarrage soigné

    /// Un morceau de direct commence souvent entre deux images complètes : le son partirait aussitôt,
    /// devant une première image figée, en avance de plusieurs secondes.
    var soigne = false
    private(set) var retenu = false
    var amorceEnCours: Bool { retenu && player.timeControlStatus == .playing }
    /// Secondes sans image sautées au démarrage, pour les infos de lecture.
    private(set) var saut = 0.0
    private var amorce: Task<Void, Never>?
    private func amorcer(_ item: AVPlayerItem) {
        retenu = true; player.isMuted = true
        let sortie = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        item.add(sortie)
        amorce = Task { [weak self, weak item] in
            var vues: [Double] = [], essais = 0, joue = 0, saute = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                guard let self, let item, self.player.currentItem === item, !Task.isCancelled else { return }
                guard item.status == .readyToPlay else { continue }
                if self.player.timeControlStatus == .paused { try? await Task.sleep(for: .milliseconds(260)); continue }
                essais += 1
                let t = item.currentTime(), enLecture = self.player.timeControlStatus == .playing
                if enLecture { joue += 1 }
                if let p = Self.image(sortie, t), vues.last.map({ p > $0 + 0.001 }) ?? true { vues.append(p) }
                // Deux images de suite, à l'heure du son : l'image avance.
                if enLecture, vues.count >= 2, let p = vues.last, abs(p - t.seconds) < 0.4 { break }
                // Vers une télé, sans piste vidéo, ou rien de mesurable en quatre secondes de lecture : on n'attend plus.
                if self.enExterieur || (enLecture && self.sansPisteVideo) || joue > (vues.isEmpty && self.image ? 35 : 100) { break }
                guard !saute, essais > 3, let r = self.reserve, r > 0.8 else { continue }
                // Pas d'image maintenant, mais une plus loin dans ce qui est déjà reçu : on y va.
                if let p = vues.last, p > t.seconds + 0.3, p - t.seconds < r - 0.4 { saute = true; self.sauter(item, t.seconds, p); vues = []; continue }
                if vues.isEmpty, let p = stride(from: 0.2, to: min(r - 0.4, 12), by: 0.2).lazy.compactMap({ Self.image(sortie, t + CMTime(seconds: $0, preferredTimescale: 600)) }).first(where: { $0 > t.seconds + 0.3 }) { saute = true; self.sauter(item, t.seconds, p) }
            }
            guard let self, let item, !Task.isCancelled, self.player.currentItem === item else { return }
            item.remove(sortie)
            self.relacher()
        }
    }
    private func sauter(_ item: AVPlayerItem, _ de: Double, _ a: Double) {
        saut = a - de
        item.seek(to: CMTime(seconds: a, preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: CMTime(value: 1, timescale: 25)) { [weak self, weak item] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, let item, self.player.currentItem === item, self.player.timeControlStatus != .paused else { return }
                if self.reserve ?? 0 > 0.8 { self.player.playImmediately(atRate: self.rythme) }
            } }
        }
    }
    /// L'instant de l'image que le lecteur montrerait à `t`, s'il en a une.
    private static func image(_ s: AVPlayerItemVideoOutput, _ t: CMTime) -> Double? {
        var vu = CMTime.invalid
        guard s.hasNewPixelBuffer(forItemTime: t), s.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &vu) != nil else { return nil }
        return vu.isNumeric ? vu.seconds : t.seconds
    }
    private func relacher() {
        amorce?.cancel(); amorce = nil
        guard retenu else { return }
        retenu = false; player.isMuted = false
        switch player.timeControlStatus { case .playing: evenement?(.lecture); case .paused: evenement?(.pause); default: evenement?(.attente) }
    }
    /// En direct, iOS attend souvent bien plus d'avance que nécessaire : deux secondes suffisent pour démarrer.
    /// Si l'avance vient à manquer, il se remet de lui-même en attente.
    var rapide = false
    private func elancer(_ item: AVPlayerItem) {
        Task { [weak self, weak item] in
            for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let item, self.player.currentItem === item, self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
                if item.status == .readyToPlay, self.reserve ?? 0 >= 2 { self.player.playImmediately(atRate: 1); return }
            }
        }
    }
    private func lirePistes(_ item: AVPlayerItem) {
        Task { [weak self] in
            for c in [AVMediaCharacteristic.audible, .legible] {
                if let g = try? await item.asset.loadMediaSelectionGroup(for: c) { self?.groupes[c] = g }
            }
            self?.evenement?(.pistes)
        }
    }
    static func explication(_ e: Error?) -> String? {
        let n = e as NSError?
        let codes = [n?.code, (n?.userInfo[NSUnderlyingErrorKey] as? NSError)?.code]
        if codes.contains(-1102) || codes.contains(-12660) { return "Accès refusé. Ton abonnement est peut-être déjà utilisé sur un autre appareil." }
        if codes.contains(-1009) { return "Pas de connexion à internet." }
        return nil
    }
    var position: Double { let s = player.currentTime().seconds; return s.isFinite ? s : 0 }
    var reserve: Double? {
        let t = player.currentTime()
        return player.currentItem?.loadedTimeRanges.lazy.map(\.timeRangeValue).first { $0.start <= t && t <= $0.end }.map { ($0.end - t).seconds }
    }
    var retard: Double {
        guard let f = player.currentItem?.seekableTimeRanges.last?.timeRangeValue.end.seconds, f.isFinite else { return 15 }
        return min(120, max(0, f - position))
    }
    /// Faux pour le direct mis en pause : reprendre ne doit pas sauter à la fin.
    var suivreDirect = true
    var image: Bool { vueApple.couche.isReadyForDisplay || enExterieur }
    var definition: CGSize { player.currentItem?.presentationSize ?? .zero }
    var sansPisteVideo: Bool {
        guard let i = player.currentItem, i.status == .readyToPlay, !enExterieur, i.presentationSize == .zero else { return false }
        let l = i.tracks.compactMap(\.assetTrack)
        return !l.isEmpty && !l.contains { $0.mediaType == .video }
    }
    var enExterieur: Bool { player.isExternalPlaybackActive }
    var duree: Double? { player.currentItem.map(\.duration.seconds).flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
    func lire() {
        // En direct, reprendre après une pause revient à l'image la plus récente.
        if suivreDirect, player.currentItem?.duration.isIndefinite == true, let fin = player.currentItem?.seekableTimeRanges.last?.timeRangeValue.end { player.seek(to: fin) }
        player.play(); if rythme != 1 { player.rate = rythme }
    }
    func pause() { player.pause() }
    func allerA(_ s: Double) { player.seek(to: CMTime(seconds: s, preferredTimescale: 600), toleranceBefore: .init(seconds: 1, preferredTimescale: 600), toleranceAfter: .init(seconds: 1, preferredTimescale: 600)) }
    private func pistes(_ c: AVMediaCharacteristic) -> [Piste] {
        (groupes[c].map { AVMediaSelectionGroup.playableMediaSelectionOptions(from: $0.options) } ?? []).enumerated()
            .filter { !$0.element.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }.map { Piste(id: $0.offset, nom: $0.element.displayName(with: Locale(identifier: "fr_FR"))) }
    }
    private func choisie(_ c: AVMediaCharacteristic) -> Int? {
        guard let g = groupes[c], let o = player.currentItem?.currentMediaSelection.selectedMediaOption(in: g) else { return nil }
        return AVMediaSelectionGroup.playableMediaSelectionOptions(from: g.options).firstIndex(of: o)
    }
    private func choisir(_ c: AVMediaCharacteristic, _ id: Int?) {
        guard let g = groupes[c] else { return }
        let l = AVMediaSelectionGroup.playableMediaSelectionOptions(from: g.options)
        player.currentItem?.select(id.flatMap { l.indices.contains($0) ? l[$0] : nil }, in: g)
    }
    var pistesAudio: [Piste] { pistes(.audible) }
    var pistesTexte: [Piste] { pistes(.legible) }
    var audioChoisi: Int? { choisie(.audible) }
    var texteChoisi: Int? { choisie(.legible) }
    func choisirAudio(_ id: Int) { choisir(.audible, id) }
    func choisirTexte(_ id: Int?) { choisir(.legible, id) }
    func remplir(_ oui: Bool) { vueApple.couche.videoGravity = oui ? .resizeAspectFill : .resizeAspect }
    func vitesse(_ v: Float) { rythme = v; player.defaultRate = v; if player.timeControlStatus != .paused { player.rate = v } }
    func fermer() { amorce?.cancel(); evenement = nil; suivi = []; player.pause(); player.replaceCurrentItem(with: nil); groupes = [:] }
}

// MARK: VLC

@MainActor final class MoteurVLC: NSObject, Moteur, VLCMediaPlayerDelegate {
    private let player = VLCMediaPlayer()
    private let toile = VueMesuree()
    var vue: UIView { toile }
    var evenement: ((EvenementMoteur) -> Void)?
    private var enLecture = false
    private var pleinEcran = false
    private var nbPistes = 0
    /// Arrêts en cours : tant qu'il en reste, le fournisseur compte encore la connexion.
    private(set) static var arrets = 0
    /// Réserve demandée en direct, en millisecondes. Remonte pour la session si la connexion ne suit pas.
    static var avanceDirect = 700
    var direct = false
    private(set) var avance = 1500

    override init() { super.init(); vue.backgroundColor = .black; player.drawable = vue; player.delegate = self
        // Le recadrage dépend de la taille : il suit la rotation et le mini-lecteur.
        toile.change = { [weak self] in if let self, self.pleinEcran { self.remplir(true) } }
    }

    func ouvrir(_ url: URL, a position: Double) {
        let m = VLCMedia(url: url)
        // En direct, moins d'avance donne l'image plus tôt ; à la première coupure, on revient à une réserve confortable.
        avance = direct ? Self.avanceDirect : 1500
        m.addOption(":network-caching=\(avance)")
        m.addOption(":http-reconnect")
        if position > 0 { m.addOption(":start-time=\(Int(position))") }
        player.media = m
        if direct { player.audio?.volume = 0; amorcer(m) }
        player.play()
    }
    /// Le son attend que l'image avance vraiment : VLC montre la première image bien avant son heure.
    private(set) var retenu = false
    private var amorce: Task<Void, Never>?
    private func amorcer(_ m: VLCMedia) {
        retenu = true
        amorce = Task { [weak self] in
            var joue = 0
            while !Task.isCancelled {
                // Le son n'existe qu'une fois le flux ouvert : on le coupe dès qu'il apparaît.
                if let s = self?.player.audio, s.volume != 0 { s.volume = 0 }
                try? await Task.sleep(for: .milliseconds(60))
                guard let self, !Task.isCancelled else { return }
                if self.player.isPlaying, self.player.time.intValue > 0 { joue += 1 }
                // Une radio n'aura jamais d'image : une seconde suffit pour le savoir.
                if m.statistics.displayedPictures >= 4 || joue > 100 || (joue > 15 && self.player.numberOfVideoTracks == 0) { break }
                if self.player.state == .paused { try? await Task.sleep(for: .milliseconds(240)) }
            }
            guard let self, !Task.isCancelled else { return }
            self.amorce = nil; self.retenu = false
            self.player.audio?.volume = 100
            if self.player.isPlaying, !self.enLecture { self.enLecture = true; self.evenement?(.lecture) }
        }
    }
    nonisolated func mediaPlayerStateChanged(_ n: Notification) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.changer() } }
    }
    nonisolated func mediaPlayerTimeChanged(_ n: Notification) {
        DispatchQueue.main.async { MainActor.assumeIsolated {
            // VLC annonce « tampon » même quand l'image avance : seul le temps qui passe fait foi.
            if !self.enLecture, !self.retenu, self.player.isPlaying { self.enLecture = true; self.evenement?(.lecture) }
            let n = Int(self.player.numberOfAudioTracks) + Int(self.player.numberOfSubtitlesTracks)
            if n != self.nbPistes { self.nbPistes = n; self.evenement?(.pistes) }
        } }
    }
    private func changer() {
        switch player.state {
        case .opening: evenement?(.attente)
        case .buffering: if !player.isPlaying { enLecture = false; evenement?(.attente) }
        case .paused: enLecture = false; evenement?(.pause)
        case .ended: enLecture = false; evenement?(.fin)
        case .error: enLecture = false; evenement?(.echec(nil))
        default: break
        }
    }
    /// Images réellement montrées depuis l'ouverture, et volume, pour les essais.
    var montrees: Int { Int(player.media?.statistics.displayedPictures ?? 0) }
    var volume: Int { Int(player.audio?.volume ?? -1) }
    var position: Double { Double(player.time.intValue) / 1000 }
    var reserve: Double? { nil }
    var retard: Double { 5 }
    var image: Bool { player.hasVideoOut }
    var amorceEnCours: Bool { retenu && player.isPlaying && player.time.intValue > 0 }
    var definition: CGSize { player.videoSize }
    var sansPisteVideo: Bool { false }
    var duree: Double? { player.media.map { Double($0.length.intValue) / 1000 }.flatMap { $0 > 0 ? $0 : nil } }
    func lire() { player.play() }
    func pause() { player.pause() }
    func allerA(_ s: Double) { player.time = VLCTime(int: Int32(max(0, s) * 1000)) }
    private func pistes(_ noms: [Any], _ ids: [Any]) -> [Piste] {
        zip(ids, noms).compactMap { (i, n) in
            guard let id = (i as? NSNumber)?.intValue, id >= 0 else { return nil }
            return Piste(id: id, nom: (n as? String ?? "Piste \(id)").replacingOccurrences(of: "Track", with: "Piste"))
        }
    }
    var pistesAudio: [Piste] { pistes(player.audioTrackNames, player.audioTrackIndexes) }
    var pistesTexte: [Piste] { pistes(player.videoSubTitlesNames, player.videoSubTitlesIndexes) }
    var audioChoisi: Int? { Int(player.currentAudioTrackIndex) }
    var texteChoisi: Int? { player.currentVideoSubTitleIndex < 0 ? nil : Int(player.currentVideoSubTitleIndex) }
    func choisirAudio(_ id: Int) { player.currentAudioTrackIndex = Int32(id) }
    func choisirTexte(_ id: Int?) { player.currentVideoSubTitleIndex = Int32(id ?? -1) }
    func remplir(_ oui: Bool) {
        pleinEcran = oui
        let t = vue.bounds.size
        guard oui, t.height > 0 else { player.videoCropGeometry = nil; return }
        "\(Int(t.width)):\(Int(t.height))".withCString { player.videoCropGeometry = UnsafeMutablePointer(mutating: $0) }
    }
    func vitesse(_ v: Float) { player.rate = v }
    func fermer() {
        amorce?.cancel(); evenement = nil; player.delegate = nil
        // L'arrêt de VLC peut durer : hors du fil principal, l'écran ne se fige pas.
        let p = player
        Self.arrets += 1
        DispatchQueue.global(qos: .userInitiated).async { p.stop(); DispatchQueue.main.async { MainActor.assumeIsolated { p.drawable = nil; Self.arrets -= 1 } } }
    }
}

/// Prévient quand sa taille change.
private final class VueMesuree: UIView {
    var change: (() -> Void)?
    private var avant = CGSize.zero
    override func layoutSubviews() { super.layoutSubviews(); if bounds.size != avant { avant = bounds.size; change?() } }
}
