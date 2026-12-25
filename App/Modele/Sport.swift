import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum Discipline: String, Codable, CaseIterable, Sendable {
    case foot, rugby, basket, moteur
    var nom: String { switch self { case .foot: "Football"; case .rugby: "Rugby"; case .basket: "Basket"; case .moteur: "Formule 1" } }
    var icone: String { switch self { case .foot: "soccerball"; case .rugby: "figure.rugby"; case .basket: "basketball.fill"; case .moteur: "flag.checkered" } }
    var duree: Double { switch self { case .foot: 6900; case .rugby: 6600; case .basket: 9000; case .moteur: 7200 } }
}

struct Match: Codable, Identifiable, Hashable, Sendable {
    enum Etat: String, Codable, Sendable { case avenir, direct, pause, fini, reporte }
    let id: String
    let debut: Date
    let discipline: Discipline
    let competition: String
    /// Vides pour un Grand Prix, qui porte alors un titre.
    let domicile: String
    let exterieur: String
    var logoDomicile: String?
    var logoExterieur: String?
    var titre: String
    var etat: Etat
    var scoreDomicile: Int?
    var scoreExterieur: Int?
    var horloge: String?
    var equipes: Bool { !domicile.isEmpty }
    func enCours(_ t: Date = .now) -> Bool { etat == .direct || etat == .pause || (etat == .avenir && debut <= t && t < debut.addingTimeInterval(discipline.duree)) }
    var libelle: String? {
        switch etat { case .pause: "Mi-temps"; case .direct: horloge ?? "En direct"; case .fini: "Terminé"; case .reporte: "Reporté"; case .avenir: enCours() ? "En direct" : nil }
    }
}

/// Calendrier public d'ESPN (sans clé), mêmes compétitions qu'Aura TV : football, rugby, basket et Formule 1.
/// Service non documenté : s'il se tait, l'écran garde ce qu'il connaît.
enum Calendrier {
    struct Ligue: Sendable { let chemin: String; let nom: String; let discipline: Discipline; var bleus = false; var jours = 7 }
    static let ligues: [Ligue] = [
        Ligue(chemin: "soccer/fra.1", nom: "Ligue 1", discipline: .foot, jours: 14), Ligue(chemin: "soccer/uefa.champions", nom: "Ligue des champions", discipline: .foot, jours: 14),
        Ligue(chemin: "soccer/uefa.europa", nom: "Europa League", discipline: .foot), Ligue(chemin: "soccer/uefa.europa.conf", nom: "Conference League", discipline: .foot),
        Ligue(chemin: "soccer/fra.2", nom: "Ligue 2", discipline: .foot), Ligue(chemin: "soccer/fra.coupe_de_france", nom: "Coupe de France", discipline: .foot, jours: 14),
        Ligue(chemin: "soccer/eng.1", nom: "Premier League", discipline: .foot), Ligue(chemin: "soccer/esp.1", nom: "Liga", discipline: .foot),
        Ligue(chemin: "soccer/ita.1", nom: "Serie A", discipline: .foot), Ligue(chemin: "soccer/ger.1", nom: "Bundesliga", discipline: .foot),
        Ligue(chemin: "soccer/uefa.nations", nom: "Ligue des nations", discipline: .foot), Ligue(chemin: "soccer/uefa.euro", nom: "Euro", discipline: .foot), Ligue(chemin: "soccer/fifa.world", nom: "Coupe du monde", discipline: .foot),
        Ligue(chemin: "soccer/fifa.worldq.uefa", nom: "Qualifications Coupe du monde", discipline: .foot, bleus: true), Ligue(chemin: "soccer/fifa.friendly", nom: "Match amical", discipline: .foot, bleus: true),
        Ligue(chemin: "rugby/270559", nom: "Top 14", discipline: .rugby, jours: 14), Ligue(chemin: "rugby/271937", nom: "Champions Cup", discipline: .rugby, jours: 14),
        Ligue(chemin: "rugby/180659", nom: "Six Nations", discipline: .rugby, jours: 14), Ligue(chemin: "rugby/17567", nom: "Nations Championship", discipline: .rugby, jours: 14),
        Ligue(chemin: "basketball/nba", nom: "NBA", discipline: .basket, jours: 3), Ligue(chemin: "racing/f1", nom: "Formule 1", discipline: .moteur, jours: 14)]
    static let importance = ["Ligue des champions", "Ligue 1", "Nations Championship", "Six Nations", "Ligue des nations", "Coupe du monde", "Euro", "Top 14", "Premier League", "NBA", "Formule 1", "Europa League", "Champions Cup", "Liga", "Serie A", "Bundesliga", "Coupe de France", "Conference League", "Ligue 2"]
    static func rang(_ c: String) -> Int { importance.firstIndex(of: c) ?? 99 }
    static func adresse(_ l: Ligue, _ dates: String) -> URL { URL(string: "https://site.api.espn.com/apis/site/v2/sports/\(l.chemin)/scoreboard?dates=\(dates)")! }

    /// Noms d'ESPN en français. Un drapeau n'est gardé que pour une sélection nationale.
    static let pays: [String: String] = [
        "France": "France", "Italy": "Italie", "Germany": "Allemagne", "Spain": "Espagne", "England": "Angleterre", "Ireland": "Irlande",
        "Scotland": "Écosse", "Wales": "Pays de Galles", "Belgium": "Belgique", "Netherlands": "Pays-Bas", "Portugal": "Portugal", "Croatia": "Croatie",
        "Türkiye": "Turquie", "Turkey": "Turquie", "South Africa": "Afrique du Sud", "New Zealand": "Nouvelle-Zélande", "Australia": "Australie", "Argentina": "Argentine",
        "Fiji": "Fidji", "Japan": "Japon", "Georgia": "Géorgie", "Switzerland": "Suisse", "Denmark": "Danemark", "Norway": "Norvège",
        "Sweden": "Suède", "Austria": "Autriche", "Poland": "Pologne", "Brazil": "Brésil", "Samoa": "Samoa", "Tonga": "Tonga",
        "Uruguay": "Uruguay", "Canada": "Canada", "United States": "États-Unis", "USA": "États-Unis", "Armenia": "Arménie", "Cyprus": "Chypre",
        "Albania": "Albanie", "Finland": "Finlande", "Czechia": "Tchéquie", "Czech Republic": "Tchéquie", "Serbia": "Serbie", "Greece": "Grèce",
        "Slovakia": "Slovaquie", "Faroe Islands": "Îles Féroé", "North Macedonia": "Macédoine du Nord", "Israel": "Israël", "Hungary": "Hongrie", "Bosnia-Herzegovina": "Bosnie-Herzégovine",
        "Bosnia and Herzegovina": "Bosnie-Herzégovine", "Latvia": "Lettonie", "Montenegro": "Monténégro", "Belarus": "Biélorussie", "San Marino": "Saint-Marin", "Romania": "Roumanie",
        "Bulgaria": "Bulgarie", "Slovenia": "Slovénie", "Iceland": "Islande", "Lithuania": "Lituanie", "Estonia": "Estonie", "Malta": "Malte",
        "Moldova": "Moldavie", "Azerbaijan": "Azerbaïdjan", "Andorra": "Andorre", "Northern Ireland": "Irlande du Nord", "Republic of Ireland": "Irlande", "Morocco": "Maroc",
        "Mexico": "Mexique", "Colombia": "Colombie", "Senegal": "Sénégal", "Algeria": "Algérie", "Tunisia": "Tunisie", "Egypt": "Égypte",
        "Cameroon": "Cameroun", "Ivory Coast": "Côte d'Ivoire", "South Korea": "Corée du Sud", "Korea Republic": "Corée du Sud", "Saudi Arabia": "Arabie saoudite", "Ecuador": "Équateur",
        "Chile": "Chili", "Peru": "Pérou", "Russia": "Russie", "Ukraine": "Ukraine", "Kosovo": "Kosovo", "Luxembourg": "Luxembourg",
        "Kazakhstan": "Kazakhstan", "Gibraltar": "Gibraltar"]
    static let clubs: [String: String] = ["Stade Francais Paris": "Stade Français", "Stade Francais": "Stade Français", "Bordeaux Begles": "Bordeaux-Bègles", "Montpellier Herault": "Montpellier"]
    private static let lieux: [String: String] = [
        "Abu Dhabi": "Abou Dhabi", "Las Vegas": "Las Vegas", "Mexico City": "Mexico", "United States": "États-Unis", "Qatar": "Qatar", "Brazil": "Brésil",
        "Japan": "Japon", "Spain": "Espagne", "Monaco": "Monaco", "Belgian": "Belgique", "British": "Grande-Bretagne", "Hungarian": "Hongrie",
        "Dutch": "Pays-Bas", "Italian": "Italie", "Australian": "Australie"]
    private static let seances: [String: String] = ["fp1": "Essais libres 1", "fp2": "Essais libres 2", "fp3": "Essais libres 3", "qual": "Qualifications", "ss": "Qualifications sprint", "sq": "Qualifications sprint", "sprint shootout": "Qualifications sprint", "sprint": "Course sprint", "sr": "Course sprint", "race": "Course"]
    static func nom(_ n: String) -> String { pays[n] ?? clubs[n] ?? n }

    static func date(_ s: String?) -> Date? {
        guard var t = s?.replacingOccurrences(of: "Z", with: "") else { return nil }
        if t.count == 16 { t += ":00" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: String(t.prefix(19)))
    }
    /// Jours de match annoncés par la compétition : évite d'interroger les jours vides. nil si elle ne les donne pas.
    static func jours(_ json: Any) -> Set<String>? {
        guard let l = ((json as? [String: Any])?["leagues"] as? [[String: Any]])?.first, l["calendarType"] as? String == "day", let c = l["calendar"] as? [String] else { return nil }
        return Set(c.map { $0.prefix(10).replacingOccurrences(of: "-", with: "") })
    }
    private static func logo(_ t: [String: Any], _ nom: String) -> String? {
        let u: String? = t["logoDark"] as? String ?? t["logo"] as? String
        guard let u, u.hasPrefix("http") else { return nil }
        return u.contains("/countries/") && !pays.values.contains(nom) ? nil : u
    }
    private static func etat(_ s: [String: Any]?, _ d: Discipline) -> (Match.Etat, String?) {
        let t = s?["type"] as? [String: Any], n = t?["name"] as? String ?? "", p = s?["period"] as? Int ?? 0, h = s?["displayClock"] as? String ?? ""
        if n.contains("POSTPONED") || n.contains("CANCELED") { return (.reporte, nil) }
        switch t?["state"] as? String {
        case "post": return (.fini, nil)
        case "in":
            if n.contains("HALFTIME") { return (.pause, nil) }
            switch d {
            case .foot, .rugby: return (.direct, h.contains("'") ? h : p == 1 ? "1re mi-temps" : p == 2 ? "2e mi-temps" : nil)
            case .basket: return (.direct, (1...4).contains(p) ? "\(p == 1 ? "1er" : "\(p)e") quart-temps" : p > 4 ? "Prolongation" : nil)
            case .moteur: return (.direct, nil)
            }
        default: return (.avenir, nil)
        }
    }
    static func lire(_ json: Any, _ l: Ligue) -> [Match] {
        var r: [Match] = []
        for e in (json as? [String: Any])?["events"] as? [[String: Any]] ?? [] {
            guard let id = e["id"] as? String else { continue }
            let seancesOuMatchs = e["competitions"] as? [[String: Any]] ?? []
            if l.discipline == .moteur {
                let gp = grandPrix(e["name"] as? String ?? "")
                for (i, c) in seancesOuMatchs.enumerated() {
                    guard let d = date(c["date"] as? String) else { continue }
                    let s = (c["type"] as? [String: Any])?["abbreviation"] as? String ?? "", (x, h) = etat(c["status"] as? [String: Any], .moteur)
                    r.append(Match(id: "\(id)-\(i)", debut: d, discipline: .moteur, competition: l.nom, domicile: "", exterieur: "", titre: "\(gp) · \(seances[s.lowercased()] ?? s)", etat: x, horloge: h))
                }
                continue
            }
            guard let c = seancesOuMatchs.first, let d = date(c["date"] as? String ?? e["date"] as? String), let q = c["competitors"] as? [[String: Any]], q.count == 2 else { continue }
            let a = q.first { $0["homeAway"] as? String == "home" } ?? q[0], b = q.first { $0["homeAway"] as? String == "away" } ?? q[1]
            guard let ta = a["team"] as? [String: Any], let tb = b["team"] as? [String: Any] else { continue }
            let na = nom(ta["shortDisplayName"] as? String ?? ta["displayName"] as? String ?? ""), nb = nom(tb["shortDisplayName"] as? String ?? tb["displayName"] as? String ?? "")
            guard !na.isEmpty, !nb.isEmpty, !l.bleus || na == "France" || nb == "France" else { continue }
            let (x, h) = etat(c["status"] as? [String: Any] ?? e["status"] as? [String: Any], l.discipline), montre = x == .direct || x == .pause || x == .fini
            r.append(Match(id: id, debut: d, discipline: l.discipline, competition: l.nom, domicile: na, exterieur: nb, logoDomicile: logo(ta, na), logoExterieur: logo(tb, nb), titre: "\(na) – \(nb)", etat: x,
                           scoreDomicile: montre ? Int(a["score"] as? String ?? "") : nil, scoreExterieur: montre ? Int(b["score"] as? String ?? "") : nil, horloge: h))
        }
        return r
    }
    /// « MSC Cruises São Paulo Grand Prix » devient « GP de São Paulo ».
    static func grandPrix(_ n: String) -> String {
        let mots = n.replacingOccurrences(of: "Grand Prix", with: "").split(separator: " ").map(String.init)
        for k in [2, 1] where mots.count >= k { let f = mots.suffix(k).joined(separator: " "); if let l = lieux[f] ?? lieux.values.first(where: { $0 == f }) { return "GP de \(l)" } }
        return "GP de \(mots.count > 2 ? mots.suffix(2).joined(separator: " ") : mots.joined(separator: " "))"
    }
}

/// Qui diffuse quoi en France, repris d'Aura TV (saison 2026-2027, vérifiée le 07/11/2026). À mettre à jour chaque saison.
struct Diffuseur: Sendable {
    let nom: String
    let motifs: [Motif]
    var categories: [String] = []
    init(_ nom: String, _ m: [String], _ categories: [String] = []) { self.nom = nom; motifs = m.map { Motif($0) }; self.categories = categories }

    static let ligue1 = Diffuseur("Ligue 1+", [#"^ligue ?1\+$"#, #"^multiplex ligue ?1\+$"#, #"^match (\d+) ligue ?1\+$"#, #"^match du .* ligue ?1\+$"#, #"ligue ?1\+"#])
    static let bein = Diffuseur("beIN SPORTS", [#"^bein sports ?1$"#, #"^bein sports ?2$"#, #"^bein sports ?3$"#, #"^bein sports max ?(\d+)$"#, "^bein sports"])
    static let canal = Diffuseur("Canal+", [#"^canal\+ foot$"#, #"^canal\+ sport 360$"#, #"^canal\+ sport$"#, #"^canal\+$"#, #"^canal\+ premier league$"#, #"^canal\+ live ?(\d+)$"#])
    static let canalF1 = Diffuseur("Canal+", [#"^canal\+$"#, #"^canal\+ sport 360$"#, #"^canal\+ sport$"#, #"^canal\+ f1$"#])
    static let daznLiga = Diffuseur("DAZN / Disney+", [#"^dazn ?(\d+)$"#, "liga"], ["laliga", "la liga"])
    static let daznSerieA = Diffuseur("DAZN", [#"^dazn ?(\d+)$"#, "serie a"], ["serie a"])
    static let franceTV = Diffuseur("France Télévisions", ["^france 2$", "^france 3$", "^france 4$", "^france tv sport"])
    static let tf1 = Diffuseur("TF1", ["^tf1$"])
    static let tf1tmc = Diffuseur("TF1 / TMC", ["^tf1$", "^tmc$"])
    static let prime = Diffuseur("Prime Video", ["prime video", #"^prime ?(\d+)$"#, #"^nba ?(\d+)$"#, "^nba tv$"])
    static let droits: [String: [Diffuseur]] = [
        "Ligue 1": [ligue1], "Ligue 2": [bein], "Coupe de France": [bein, franceTV], "Ligue des champions": [canal], "Europa League": [canal], "Conference League": [canal], "Premier League": [canal],
        "Liga": [daznLiga], "Serie A": [daznSerieA], "Bundesliga": [bein], "Ligue des nations": [tf1], "Match amical": [tf1], "Top 14": [canal], "Champions Cup": [bein, franceTV], "Six Nations": [franceTV, tf1],
        "Nations Championship": [tf1tmc], "Formule 1": [canalF1], "NBA": [bein, prime]]
    /// Compétitions de sélections : seuls les matchs des Bleus ont un diffuseur sûr en France.
    static func pour(_ m: Match) -> [Diffuseur] {
        let selections = ["Ligue des nations", "Match amical", "Euro", "Coupe du monde", "Qualifications Coupe du monde"]
        return selections.contains(m.competition) && m.domicile != "France" && m.exterieur != "France" ? [] : droits[m.competition] ?? []
    }
    private static let espaces = Motif(#"[^a-z0-9+]+"#)
    static func normer(_ s: String) -> String { espaces.remplacer(s.pourRecherche, " ").trimmingCharacters(in: .whitespaces) }
    private func rang(_ n: String, _ cats: [String]) -> Int? {
        for (i, m) in motifs.enumerated() { if let g = m.groupes(n) { return i * 1000 + (g.count > 1 ? Int(g[1]) ?? 0 : 0) } }
        return !categories.isEmpty && cats.contains { c in categories.contains { c.contains($0) } } ? 50_000 : nil
    }
    /// Les chaînes françaises du catalogue qui portent ce diffuseur, la plus probable en premier.
    func chaines(_ l: [Poste], _ noms: [String: String]) -> [Poste] { chaines(l.filter(\.francais).map { (Self.normer($0.nom), $0) }, noms) }
    /// Avec les noms déjà normalisés, pour ne pas refaire ce travail à chaque diffuseur.
    func chaines(_ l: [(String, Poste)], _ noms: [String: String]) -> [Poste] {
        l.compactMap { (n, p) -> (Int, Poste)? in
            guard let r = rang(n, p.categories.compactMap { noms[$0] }) else { return nil }
            return (r, p)
        }.sorted { $0.0 < $1.0 }.map(\.1)
    }
    /// L'émission annonce-t-elle ce match, à cette heure ?
    static func annonce(_ p: Programme, _ m: Match) -> Bool {
        guard p.debut <= m.debut.addingTimeInterval(1200), p.debut >= m.debut.addingTimeInterval(-4500), p.fin > m.debut else { return false }
        let t = " " + (p.titre + " " + p.resume.prefix(160)).pourIndex + " "
        if !m.equipes { return t.contains(" formule 1 ") || t.contains(" f1 ") || t.contains(" grand prix ") }
        func citee(_ e: String) -> Bool {
            let mots = (e == "PSG" ? "psg paris" : e).pourIndex.split(separator: " ").filter { $0.count >= 3 && !["the", "les", "city", "united", "club", "stade"].contains($0) }
            return mots.contains { t.contains(" \($0)") }
        }
        return citee(m.domicile) && citee(m.exterieur)
    }
}
