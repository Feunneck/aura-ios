import Foundation

/// Ce que l'appli prépare pour ses widgets : des titres et des images, jamais d'identifiants ni d'adresses de lecture.
struct ContenuWidgets: Codable, Equatable {
    struct Carte: Codable, Equatable, Identifiable { let id: String; let titre: String; let detail: String; let image: String?; let graine: Int; var avancement: Double = 0; let lien: String }
    struct Emission: Codable, Equatable { let titre: String; let debut: Date; let fin: Date }
    struct Chaine: Codable, Equatable, Identifiable { let id: Int; let nom: String; let image: String?; let emissions: [Emission]; let lien: String
        func emission(_ t: Date) -> Emission? { emissions.first { $0.debut <= t && $0.fin > t } }
    }
    var films: [Carte] = []
    var series: [Carte] = []
    var reprendre: [Carte] = []
    var chaines: [Chaine] = []

    static let groupe = "group.io.aura.lecteur"
    /// AltStore renomme le groupe partagé en signant : il écrit le vrai nom dans la fiche de l'appli.
    static let dossier: URL? = {
        let l = (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []).filter { $0.hasPrefix(groupe) } + [groupe]
        return l.lazy.compactMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }.first?.appending(path: "Widgets")
    }()
    static func lire() -> ContenuWidgets? {
        guard let u = dossier?.appending(path: "contenu.json"), let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(ContenuWidgets.self, from: d)
    }
    /// Titres et heures inventés, pour la galerie de widgets et la démonstration.
    static let exemple: ContenuWidgets = {
        func c(_ i: Int, _ t: String, _ d: String, _ a: Double = 0) -> Carte { Carte(id: "x\(i)", titre: t, detail: d, image: nil, graine: 100 + i * 7, avancement: a, lien: "aura://accueil") }
        let h = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
        func p(_ i: Int, _ n: String, _ t: String, _ s: String) -> Chaine { Chaine(id: i, nom: n, image: nil, emissions: [Emission(titre: t, debut: h.addingTimeInterval(-1200), fin: h.addingTimeInterval(5400)), Emission(titre: s, debut: h.addingTimeInterval(5400), fin: h.addingTimeInterval(9000))], lien: "aura://direct") }
        return ContenuWidgets(films: [c(1, "La Traversée du Nord", "2026"), c(2, "Lune Froide", "2026"), c(3, "Le Dernier Phare", "2025"), c(4, "Sable et Silence", "2025"), c(5, "Orbite Neuf", "2024"), c(6, "Minuit à Lisbonne", "2026"), c(7, "Haute Mer", "2025"), c(8, "Le Signal", "2026")],
                              series: [c(11, "Brigade des Neiges", "2026"), c(12, "Les Marées", "2025"), c(13, "Station 9", "2026"), c(14, "Le Clan", "2024"), c(15, "Nord Magnétique", "2026"), c(16, "L'Herbier", "2025"), c(17, "Canal 12", "2026"), c(18, "Racines", "2025")],
                              reprendre: [c(21, "Brigade des Neiges", "S1 É3", 0.4), c(22, "Lune Froide", "Reste 48 min", 0.7), c(23, "Les Marées", "À suivre · S2 É1")],
                              chaines: [p(1, "Aurore 1", "Nuit polaire", "Le journal"), p(2, "Stade Nova", "Horizons lointains", "La dernière étape"), p(3, "Boréale", "Au fil de l'eau", "Plein sud"), p(4, "Info Continu", "Le grand direct", "Le journal")])
    }()
}
