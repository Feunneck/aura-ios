import Foundation

/// Contenus inventés et flux de test publics d'Apple : sert à découvrir l'appli et aux captures automatiques.
struct SourceDemo: Source {
    private static let noms: [(String, String)] = [
        ("|FR| Aurore 1 HD", "gen"), ("|FR| Aurore 1 FHD", "gen4"), ("|FR| Aurore 1 4K HDR UHD (Version Longue)", "gen4"), ("Boréale FHD", "gen"), ("Canal Lune HD", "gen"), ("Midi 7 HD", "gen"), ("Ville Lumière FHD", "gen"),
        ("Stade Nova 4K", "sport"), ("Stade Nova HD", "sport"), ("Vélodrome HD", "sport"), ("Grand Large Sport FHD", "sport"),
        ("Ciné Comète 4K", "cine"), ("Pellicule FHD", "cine"), ("Minuit Séries HD", "cine"),
        ("Planète Bleue FHD", "doc"), ("Archives HD", "doc"), ("Petit Renard HD", "enf"), ("Info Continu HD", "info")]
    private static let emissions = ["Le grand direct", "Horizons lointains", "La dernière étape", "Nuit polaire", "Au fil de l'eau", "Le journal", "Les bâtisseurs", "Plein sud"]
    private static let titresFilms: [(String, Int, String, Double)] = [
        ("La Traversée du Nord", 2026, "aventure", 8.4), ("Lune Froide", 2026, "sf", 7.9), ("Le Dernier Phare", 2025, "drame", 8.1), ("Sable et Silence", 2025, "aventure", 7.2),
        ("Minuit à Lisbonne", 2026, "drame", 7.6), ("Orbite Neuf", 2024, "sf", 8.0), ("Les Voisins d'en Haut", 2025, "comedie", 6.8), ("Trois Jours en Mai", 2023, "comedie", 7.1),
        ("Le Signal", 2025, "sf", 7.4), ("Haute Mer", 2024, "aventure", 7.7), ("Une Valise de Trop", 2026, "comedie", 6.9), ("L'Atelier des Ombres", 2023, "drame", 8.2),
        ("Forêt Rouge", 2024, "aventure", 7.0), ("Protocole Zéro", 2026, "sf", 7.8), ("Mariage en Kit", 2024, "comedie", 6.5), ("Les Heures Claires", 2025, "drame", 7.5)]
    private static let titresSeries: [(String, Int, String, Double)] = [
        ("Brigade des Neiges", 2025, "policier", 8.3), ("Les Marées", 2026, "drame", 8.0), ("Station Delta", 2024, "sf", 7.9), ("Rue des Lilas", 2026, "comedie", 7.3),
        ("Le Dossier Vannier", 2025, "policier", 8.6), ("Terres Hautes", 2023, "drame", 7.8), ("Nébuleuse", 2026, "sf", 8.1), ("Colocs", 2024, "comedie", 7.0)]
    private static let synopsis = [
        "Quand la dernière liaison disparaît, une équipe que tout oppose doit traverser un territoire où plus personne ne répond.",
        "Un retour au pays, une promesse oubliée et une nuit qui change tout. Personne n'en sortira tout à fait indemne.",
        "Elle pensait passer trois jours au calme. Elle va découvrir ce que tout le village préfère taire."]

    func infos() async throws -> InfosCompte { InfosCompte(expiration: nil, connexionsMax: 1, connexionsActives: 0) }
    func categories(_ type: TypeContenu) async throws -> [Categorie] {
        let l: [(String, String)] = switch type {
        case .direct: [("gen", "FR TNT HD (France)"), ("gen4", "FR TNT FHD / 4K (France)"), ("sport", "Sport"), ("cine", "Cinéma et séries"), ("doc", "Documentaires"), ("enf", "Jeunesse"), ("info", "Info")]
        case .films: [("aventure", "Aventure"), ("sf", "Science-fiction"), ("drame", "Drame"), ("comedie", "Comédie")]
        case .series: [("policier", "Policier"), ("drame", "Drame"), ("sf", "Science-fiction"), ("comedie", "Comédie")]
        }
        return l.map { Categorie(id: $0.0, nom: $0.1) }
    }
    func chaines() async throws -> [Chaine] {
        Self.noms.enumerated().map { Chaine(id: 9001 + $0.offset, nom: $0.element.0, logo: nil, categorie: $0.element.1, archive: $0.offset % 2 == 0 ? 7 : 0, guide: true) }
    }
    func films(_ categories: [Categorie]) async throws -> [Film] {
        Self.titresFilms.enumerated().map { (i, f) in
            let base = Version(id: 100 + i, nom: "MULTI · FHD", langue: "MULTI", poids: 3, format: "mp4", categorie: f.2)
            let autres = i % 3 == 0 ? [Version(id: 300 + i, nom: "4K HDR", langue: nil, poids: 4, format: "mp4", categorie: f.2), Version(id: 400 + i, nom: "VOSTFR · HD", langue: "VOSTFR", poids: 2, format: "mp4", categorie: f.2)] : []
            return Film(titre: f.0, cle: f.0.pourIndex, annee: f.1, affiche: "demo:\(100 + i)", note: f.3, ajout: 1000 - i, tmdb: 0, versions: [base] + autres, bandeAnnonce: nil)
        }
    }
    func series(_ categories: [Categorie]) async throws -> [Serie] {
        Self.titresSeries.enumerated().map { (i, s) in
            Serie(titre: s.0, cle: s.0.pourIndex, annee: s.1, affiche: "demo:\(500 + i)", fond: nil, note: s.3, ajout: 1000 - i, tmdb: 0, versions: [Version(id: 500 + i, nom: "MULTI · FHD", langue: "MULTI", poids: 3, format: "", categorie: s.2)],
                  resume: Self.synopsis[i % 3], genre: "Drame", distribution: "Camille Roux, Idris Lenoir, Anna Valcourt")
        }
    }
    func programmes(_ chaine: Chaine, complet: Bool) async -> [Programme]? {
        let ecart: Int = 600 + (chaine.id * 397) % 2400
        let base: Date = Date.now.addingTimeInterval(-Double(ecart))
        let bornes: ClosedRange<Int> = complet ? -20...20 : 0...10
        var l: [Programme] = []
        for i in bornes {
            let rang: Int = (chaine.id + (i + 40) * 3) % Self.emissions.count
            let debut: Date = base.addingTimeInterval(Double(i * 3600))
            l.append(Programme(titre: Self.emissions[rang], resume: "Programme de démonstration.", debut: debut, fin: debut.addingTimeInterval(3600),
                               rejouable: i < 0 && chaine.archive > 0, debutServeur: "2026-01-01 20:00:00"))
        }
        return l
    }
    func details(film: Version) async throws -> Details {
        Details(resume: Self.synopsis[film.id % 3], genre: "Aventure, Drame", distribution: "Camille Roux, Idris Lenoir, Anna Valcourt", realisation: "Jeanne Astier", duree: 6780)
    }
    func details(serie: Version) async throws -> Details {
        let titres = ["Le départ", "Sous la glace", "Contre-jour", "La ligne", "Retour", "Sans témoin"]
        var l: [Episode] = []
        for s in 1...2 {
            for n in 1...6 {
                let id: Int = serie.id * 1000 + s * 100 + n
                l.append(Episode(id: id, saison: s, numero: n, titre: titres[(n + s) % 6], resume: Self.synopsis[n % 3], image: "demo:\(id)", duree: 2880 + n * 60, format: "mp4"))
            }
        }
        return Details(resume: "", genre: "Drame", realisation: "Jeanne Astier", episodes: l)
    }
    func flux(_ c: Cible) -> [Flux] {
        let direct = ["https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_4x3/bipbop_4x3_variant.m3u8", "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8"]
        let vod = "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_ts/master.m3u8"
        let (texte, q, id): (String, String?, Int?) = switch c {
        case .chaine(let c), .rediffusion(let c, _): (direct[c.id == 9001 ? 0 : c.id % 2], c.qualite, c.id)
        default: (vod, nil, nil)
        }
        let url = URL(string: texte)!
        // « -noir » : une chaîne dont le lecteur d'Apple ne tire que du son.
        let noir = id != nil && ProcessInfo.processInfo.arguments.contains("-noir")
        let l = [Flux(url: noir ? URL(string: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_4x3/gear0/prog_index.m3u8")! : url, moteur: .natif, format: .hls, qualite: q, chaine: id), Flux(url: url, moteur: .vlc, format: .hls, qualite: q, chaine: id)]
        return ProcessInfo.processInfo.arguments.contains("-vlc") ? [l[1]] : l
    }
    func grilleComplete() -> URL? { nil }
}
