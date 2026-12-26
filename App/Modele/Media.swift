import Foundation

/// Ce que le lecteur (ou la télé) doit jouer, avec toutes les façons de le lire.
struct Media: Identifiable, Hashable, Sendable {
    enum Contexte: Hashable, Sendable {
        case poste(Poste), rediffusion(Poste, Programme), film(Film, Version), episode(Serie, Episode, suite: [Episode])
        /// Lecture retrouvée sur la télé après avoir quitté l'appli.
        case externe(direct: Bool)
    }
    let id: String
    let titre: String
    var sousTitre: String
    let image: String?
    let contexte: Contexte
    var flux: [Flux]
    var enDirect: Bool { switch contexte { case .poste: true; case .externe(let d): d; default: false } }
    var poste: Poste? { switch contexte { case .poste(let p), .rediffusion(let p, _): p; default: nil } }
    /// Films et épisodes retiennent la position ; pas les rediffusions, qui disparaissent du serveur.
    var retientPosition: Bool { switch contexte { case .film, .episode: true; default: false } }
    var suivant: Episode? { if case .episode(_, _, let suite) = contexte { suite.first } else { nil } }
}

/// Une façon d'envoyer un contenu au Chromecast.
struct EnvoiTele: Hashable, Sendable {
    let url: URL
    let type: String
    let format: Flux.Format
    let parIPhone: Bool
    /// MKV téléchargé, présenté à la télé en petits morceaux, son converti si besoin.
    var decoupe = false

    /// Un MKV au son courant part tel quel. Avec du Dolby, plusieurs langues ou des sous-titres, la télé a besoin d'aide.
    private static func local(_ f: Flux) -> [EnvoiTele] {
        let brut = EnvoiTele(url: f.url, type: f.format == .mkv ? "video/x-matroska" : "video/mp4", format: f.format, parIPhone: true)
        guard f.format == .mkv, let m = Matroska(f.url) else { return [brut] }
        let aide = EnvoiTele(url: f.url, type: "application/x-mpegURL", format: .hls, parIPhone: true, decoupe: true)
        let simple = m.sons.count <= 1 && m.textes.isEmpty && m.sons.allSatisfy { Decoupage.sonCourant($0.codec) }
        return simple ? [brut, aide] : [aide, brut]
    }
    /// D'abord l'adresse directe (l'iPhone peut alors être éteint), puis par l'iPhone, qui ajoute les autorisations
    /// que le Chromecast exige et que beaucoup de serveurs oublient.
    /// Sauf réglage contraire, tout passe par l'iPhone : l'adresse directe donnerait les identifiants à la télé et au réseau.
    static func plan(_ m: Media, direct: Bool = false) -> [EnvoiTele] {
        var directs: [EnvoiTele] = [], relais: [EnvoiTele] = [], secours: [EnvoiTele] = [], vus = Set<URL>()
        // Un fichier téléchargé passe devant : l'iPhone l'envoie par le Wi-Fi, sans toucher à internet.
        let locaux = m.flux.first { $0.url.isFileURL && ($0.format == .mp4 || $0.format == .mkv) }.map { local($0) } ?? []
        for f in m.flux where !f.url.isFileURL && vus.insert(f.url).inserted {
            switch f.format {
            case .hls:
                directs.append(EnvoiTele(url: f.url, type: "application/x-mpegURL", format: .hls, parIPhone: false))
                relais.append(EnvoiTele(url: f.url, type: "application/x-mpegURL", format: .hls, parIPhone: true))
            case .ts: continue
            case .mp4: directs.append(EnvoiTele(url: f.url, type: "video/mp4", format: .mp4, parIPhone: false)); relais.append(EnvoiTele(url: f.url, type: "video/mp4", format: .mp4, parIPhone: true))
            case .mkv, .autre:
                directs.append(EnvoiTele(url: f.url, type: f.format == .mkv ? "video/x-matroska" : "video/mp4", format: f.format, parIPhone: false))
                relais.append(EnvoiTele(url: f.url, type: f.format == .mkv ? "video/x-matroska" : "video/mp4", format: f.format, parIPhone: true))
                // Beaucoup de serveurs savent aussi redécouper leurs fichiers en HLS.
                let hls = f.url.deletingPathExtension().appendingPathExtension("m3u8")
                secours.append(EnvoiTele(url: hls, type: "application/x-mpegURL", format: .hls, parIPhone: true))
            }
        }
        guard direct else { return Array(locaux + secours.prefix(1) + relais.prefix(2)) }
        // Une seule qualité par essai direct, sinon l'attente devient trop longue sur la télé.
        return Array(locaux + directs.prefix(1) + relais.prefix(1) + secours.prefix(1) + directs.dropFirst().prefix(1) + relais.dropFirst().prefix(1))
    }
}
