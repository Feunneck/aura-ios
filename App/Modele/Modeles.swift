import Foundation

struct Compte: Codable, Equatable {
    var serveur: URL
    var utilisateur: String
    var motDePasse: String

    /// Accepte « http://hote:port », « hote:port », ou un lien M3U complet contenant déjà les identifiants.
    init?(saisie: String, utilisateur: String, motDePasse: String) {
        var texte = saisie.trimmingCharacters(in: .whitespacesAndNewlines)
        if !texte.lowercased().hasPrefix("http://"), !texte.lowercased().hasPrefix("https://") { texte = "http://" + texte }
        guard let morceaux = URLComponents(string: texte), let hote = morceaux.host, !hote.isEmpty else { return nil }
        let valeur = { (nom: String) in morceaux.queryItems?.first { $0.name == nom }?.value ?? "" }
        let nom = utilisateur.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = motDePasse.trimmingCharacters(in: .whitespacesAndNewlines)
        self.utilisateur = nom.isEmpty ? valeur("username") : nom
        self.motDePasse = secret.isEmpty ? valeur("password") : secret
        guard !self.utilisateur.isEmpty, !self.motDePasse.isEmpty else { return nil }
        var base = URLComponents()
        base.scheme = morceaux.scheme?.lowercased()
        base.host = hote
        base.port = morceaux.port
        guard let url = base.url else { return nil }
        serveur = url
    }
}

struct InfosCompte: Sendable {
    let expiration: Date?
    let connexionsMax: Int?
    let connexionsActives: Int?
    /// Vide quand le serveur ne le précise pas.
    var formats: [String] = []
    /// Fuseau du serveur : les adresses de rediffusion sont à son heure.
    var fuseau: String?
}

struct Categorie: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let nom: String
    var estAdulte: Bool { nom.range(of: #"\b(xxx|adultes?|adults?|18\s*\+|porn\w*)\b|\+\s*18|18\+"#, options: [.regularExpression, .caseInsensitive]) != nil }
    private static let sigles: Set<String> = ["FR", "TNT", "TV", "HD", "FHD", "4K", "HDR", "HDR10", "UHD", "IMAX", "NBA", "F1", "UFC", "DAZN", "HBO", "MLS", "UK", "USA", "US", "CA", "PPV", "LNB", "OSN", "HD", "3D", "BE", "DZ", "MA", "TN", "VOST", "PL", "CBS", "AF", "AD", "AR", "STC", "DSTV", "BBC"]
    private static let liaisons: Set<String> = ["DE", "DU", "DES", "ET", "LA", "LE", "LES", "EN", "AU", "AUX", "À", "OU", "THE", "OF", "BY"]
    /// « COMEDIE ( STUDIO A| STUDIO B | … ) » devient « Comedie », « FR STADES (France) » reste lisible.
    var nomCourt: String {
        var t = nom
        if let r = t.range(of: #"\([^)]*\|[^)]*\|[^)]*\)"#, options: .regularExpression) { t.removeSubrange(r) }
        t = t.replacingOccurrences(of: #"\s*\|\s*"#, with: " / ", options: .regularExpression).replacingOccurrences(of: #"\(\s+"#, with: "(", options: .regularExpression)
            .replacingOccurrences(of: #"\s+\)"#, with: ")", options: .regularExpression).trimmingCharacters(in: CharacterSet(charactersIn: " /!"))
        guard t.filter(\.isUppercase).count > t.filter(\.isLowercase).count else { return t }
        return t.split(separator: " ").enumerated().map { i, m -> String in
            let coeur = m.trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            if coeur.split(separator: "/").allSatisfy({ Self.sigles.contains(String($0)) }) || m.contains("+") && m.count < 4 { return String(m) }
            if i > 0, Self.liaisons.contains(coeur) { return m.lowercased() }
            let bas = m.lowercased()
            guard let k = bas.firstIndex(where: \.isLetter) else { return bas }
            return bas[..<k] + bas[k].uppercased() + bas[bas.index(after: k)...]
        }.joined(separator: " ")
    }
}

// MARK: direct

struct Chaine: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let nom: String
    let logo: String?
    let categorie: String
    /// Nombre de jours de rediffusion conservés par le serveur.
    var archive: Int = 0
    /// Le serveur connaît le programme de cette version.
    var guide = false
    /// Nom de la chaîne dans la grille complète, en minuscules.
    var epg: String?
    var etiquette = ""
    var poids = 0
    var qualite: String? { Regroupement.qualite(poids) }
    /// « Full HD », « 4K · HDR », « HD · secours ».
    var libelle: String { Regroupement.libelle(nom, poids) }
}

/// Une chaîne telle qu'on la voit : toutes ses qualités sont rangées derrière une seule carte.
struct Poste: Codable, Identifiable, Hashable, Sendable {
    let nom: String
    let cle: String
    let groupe: String
    let variantes: [Chaine]
    let categories: [String]
    var id: Int { variantes[0].id }
    var logo: String? { variantes.lazy.compactMap(\.logo).first }
    /// Le programme est lu sur la version qui garde les rediffusions, souvent une seule des qualités.
    var pourGuide: Chaine { variantes.first { $0.guide && $0.archive > 0 } ?? variantes.first { $0.guide } ?? variantes[0] }
    var archive: Int { variantes.map(\.archive).max() ?? 0 }
    var epg: String? { pourGuide.epg ?? variantes.lazy.compactMap(\.epg).first }
    /// Une chaîne étrangère porte son pays : « beIN SPORTS 1 · AR ».
    var francais: Bool {
        guard let r = nom.range(of: " · ", options: .backwards) else { return true }
        let p = nom[r.upperBound...]
        return !((2...3).contains(p.count) && p.allSatisfy { $0.isASCII && $0.isUppercase })
    }
    var qualites: [String] { Set(variantes.map(\.poids)).sorted(by: >).compactMap(Regroupement.qualite) }

    /// `categories` : nom de chaque catégorie d'origine ; `vers` : catégorie fusionnée.
    static func regrouper(_ chaines: [Chaine], categories: [String: String], vers: [String: String]) -> [Poste] {
        var ordre: [String] = [], paquets: [String: [(Chaine, Int, Int)]] = [:], noms: [String: String] = [:]
        for (i, c) in chaines.enumerated() {
            let (nom, k) = Regroupement.chaine(c.nom), cat = categories[c.categorie] ?? ""
            if paquets[k] == nil { ordre.append(k); noms[k] = nom }
            var x = c
            x.poids = Regroupement.poids(c.nom, cat); x.etiquette = Regroupement.etiquette(c.nom, String(nom.split(separator: "·").first ?? "").trimmingCharacters(in: .whitespaces), cat)
            paquets[k, default: []].append((x, Regroupement.rang(c.nom, cat), i))
        }
        return ordre.map { k in
            let l = paquets[k]!.sorted { ($1.1, $0.2) < ($0.1, $1.2) }.map(\.0)
            var cats: [String] = []
            for c in l { let v = vers[c.categorie] ?? c.categorie; if !cats.contains(v) { cats.append(v) } }
            return Poste(nom: noms[k]!, cle: noms[k]!.pourIndex, groupe: k, variantes: l, categories: cats)
        }
    }
}

struct Programme: Identifiable, Hashable, Sendable {
    let titre: String
    let resume: String
    let debut: Date
    let fin: Date
    var rejouable = false
    /// Heure de début dans le fuseau du serveur, exigée par l'adresse de rediffusion.
    var debutServeur: String?
    var id: Date { debut }
    var minutes: Int { max(1, Int((fin.timeIntervalSince(debut) / 60).rounded())) }

    func avancement(a date: Date = .now) -> Double {
        let duree = fin.timeIntervalSince(debut)
        return duree > 0 ? min(1, max(0, date.timeIntervalSince(debut) / duree)) : 0
    }
    /// « encore 25 min ».
    func reste(_ date: Date = .now) -> String { "encore " + Int(max(60, fin.timeIntervalSince(date).rounded(.up))).dureeLisible }
    var horaire: String { "\(debut.heure) à \(fin.heure)" }
}

// MARK: films et séries

/// Une version d'un film ou d'une série : langue, qualité, fichier.
struct Version: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let nom: String
    let langue: String?
    let poids: Int
    let format: String
    let categorie: String
    var qualite: String? { Regroupement.qualite(poids) }
}

struct Film: Codable, Identifiable, Hashable, Sendable {
    let titre: String
    let cle: String
    let annee: Int?
    let affiche: String?
    let note: Double?
    let ajout: Int
    let tmdb: Int
    let versions: [Version]
    let bandeAnnonce: String?
    var id: Int { versions[0].id }
    var qualite: String? { Regroupement.qualite(versions.map(\.poids).max() ?? 0) }
    var categories: Set<String> { Set(versions.map(\.categorie)) }
    var cleListe: String { "film-\(id)" }
}

struct Serie: Codable, Identifiable, Hashable, Sendable {
    let titre: String
    let cle: String
    let annee: Int?
    let affiche: String?
    let fond: String?
    let note: Double?
    let ajout: Int
    let tmdb: Int
    let versions: [Version]
    let resume: String
    let genre: String
    let distribution: String
    var id: Int { versions[0].id }
    var categories: Set<String> { Set(versions.map(\.categorie)) }
    var cleListe: String { "serie-\(id)" }
    /// Commune à toutes les versions : un épisode vu en VF l'est aussi en VOSTFR.
    func cleEpisode(_ saison: Int, _ numero: Int) -> String { "ep:\(cle)|\(annee ?? 0):\(saison):\(numero)" }
}

struct Episode: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let saison: Int
    let numero: Int
    let titre: String
    let resume: String
    let image: String?
    let duree: Int?
    let format: String
    var code: String { "S\(saison) É\(numero)" }
    /// Sans le résumé, pour l'historique.
    var leger: Episode { Episode(id: id, saison: saison, numero: numero, titre: titre, resume: "", image: image, duree: duree, format: format) }
}

struct Details: Sendable {
    var resume = ""
    var genre = ""
    var distribution = ""
    var realisation = ""
    var annee: Int?
    var duree: Int?
    var note: Double?
    var fond: String?
    var affiche: String?
    var bandeAnnonce: String?
    var format: String?
    var episodes: [Episode] = []
    var saisons: [Int] { Array(Set(episodes.map(\.saison))).sorted { ($0 == 0 ? .max : $0) < ($1 == 0 ? .max : $1) } }
}

/// Où l'on s'est arrêté dans un film ou un épisode.
struct Reprise: Codable, Hashable, Sendable {
    var film: Int?
    var serie: Int?
    var episode: Episode?
    /// Proposé dans « Reprendre » une fois l'épisode terminé.
    var suivant: Episode?
    var position: Double
    var duree: Double
    var date: Date
    var avancement: Double { duree > 0 ? min(1, position / duree) : 0 }
    /// Générique de fin compris.
    var terminee: Bool { avancement > 0.94 }
    /// Une valeur absurde (fichier abîmé ou trafiqué) ferait planter l'affichage des durées.
    var plausible: Bool { position.isFinite && duree.isFinite && (0...360_000).contains(position) && (0...360_000).contains(duree) }
}

// MARK: texte

extension String {
    /// Minuscules sans accents, pour une recherche tolérante.
    var pourRecherche: String { folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR")) }
    /// Mots sans accents ni ponctuation, séparés par une espace : « L'Été ! » devient « l ete ».
    var pourIndex: String {
        var r = "", espace = false
        for c in pourRecherche.unicodeScalars {
            if CharacterSet.alphanumerics.contains(c) { if espace, !r.isEmpty { r.append(" ") }; r.unicodeScalars.append(c); espace = false } else { espace = true }
        }
        return r
    }
    func correspond(a recherche: String) -> Bool {
        let cible = pourRecherche
        return recherche.pourRecherche.split(separator: " ").allSatisfy { cible.contains($0) }
    }
}
extension Date {
    /// La soirée se compte à l'heure de Paris, où que soit l'iPhone : 21 h 15 en France.
    static func soiree(_ t: Date = .now) -> Date {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Paris")!
        let s = c.date(bySettingHour: 21, minute: 15, second: 0, of: t)!
        return t > s.addingTimeInterval(9000) ? c.date(byAdding: .day, value: 1, to: s)! : s
    }
    var heure: String { formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale(identifier: "fr_FR"))) }
}
extension Int {
    /// 6 780 secondes → « 1 h 53 ».
    var dureeLisible: String { let m = self / 60; return m >= 60 ? "\(m / 60) h \(String(format: "%02d", m % 60))" : "\(Swift.max(1, m)) min" }
}
