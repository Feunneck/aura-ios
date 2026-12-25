import Foundation
import Observation

/// Calendrier sportif : gardé sur l'iPhone, rafraîchi seulement quand un écran l'affiche.
@MainActor @Observable
final class SportMagasin {
    private(set) var matchs: [Match] = []
    private(set) var charge = false
    private(set) var muet = false
    /// Chaîne dont le programme annonce le match.
    private(set) var trouvees: [String: Poste] = [:]
    @ObservationIgnored private var lu = Date.distantPast
    @ObservationIgnored private var parDiffuseur: [String: [Poste]] = [:]
    @ObservationIgnored private var tailleCatalogue = -1
    @ObservationIgnored private var verifies: Set<String> = []
    @ObservationIgnored private var scoresLus = Date.distantPast
    @ObservationIgnored private var relie = false
    @ObservationIgnored private var guideVu: Date?
    /// Chaînes possibles de chaque match, prêtes à afficher.
    private(set) var possibles: [String: [Poste]] = [:]
    private nonisolated static var fichier: URL { URL.cachesDirectory.appending(path: "sport-1.json") }
    private struct Cache: Codable { let date: Date; let matchs: [Match] }

    func ouvrir(_ m: Magasin) async {
        if matchs.isEmpty, let d = try? Data(contentsOf: Self.fichier), let c = try? JSONDecoder().decode(Cache.self, from: d) { matchs = c.matchs.filter { $0.debut > .now.addingTimeInterval(-86400) }; lu = c.date }
        if m.demo { matchs = Self.demo; await relier(m); return }
        if Date.now.timeIntervalSince(lu) > 3600 || matchs.isEmpty { await actualiser() } else { await scores() }
        await relier(m)
    }
    func actualiser() async {
        guard !charge else { return }
        charge = true; defer { charge = false }
        let (l, noms) = await Self.lireTout(Calendrier.ligues)
        muet = noms.isEmpty
        guard !noms.isEmpty else { return }
        // Une compétition muette ne doit pas effacer ce qu'on savait d'elle.
        matchs = Self.trier(l + matchs.filter { !noms.contains($0.competition) && $0.debut > .now.addingTimeInterval(-21600) })
        lu = .now; ecrire()
    }
    /// Seulement les compétitions qui ont un match en cours ou imminent.
    func scores() async {
        guard Date.now.timeIntervalSince(scoresLus) > 45 else { return }
        scoresLus = .now
        let t = Date.now, chaudes = Set(matchs.filter { $0.enCours() || ($0.etat == .avenir && $0.debut > t.addingTimeInterval(-14400) && $0.debut < t.addingTimeInterval(1800)) }.map(\.competition))
        guard !chaudes.isEmpty else { return }
        let (l, noms) = await Self.lireTout(Calendrier.ligues.filter { chaudes.contains($0.nom) }, jourSeul: true)
        guard !noms.isEmpty else { return }
        let neufs = Dictionary(l.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        matchs = Self.trier(matchs.map { neufs[$0.id] ?? $0 }); ecrire()
    }
    private static func trier(_ l: [Match]) -> [Match] {
        var vus = Set<String>()
        return l.filter { vus.insert($0.id).inserted }.sorted { ($0.debut, Calendrier.rang($0.competition), $0.id) < ($1.debut, Calendrier.rang($1.competition), $1.id) }
    }
    private func ecrire() { if let d = try? JSONEncoder().encode(Cache(date: lu, matchs: matchs)) { try? d.write(to: Self.fichier) } }

    private nonisolated static func jour(_ n: Int) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd"
        return f.string(from: .now.addingTimeInterval(Double(n) * 86400))
    }
    private nonisolated static func json(_ l: Calendrier.Ligue, _ dates: String) async -> Any? {
        var r = URLRequest(url: Calendrier.adresse(l, dates), cachePolicy: .reloadIgnoringLocalCacheData); r.timeoutInterval = 10
        guard let (d, h) = try? await URLSession.shared.data(for: r), (h as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }
    private nonisolated static func lireTout(_ ligues: [Calendrier.Ligue], jourSeul: Bool = false) async -> ([Match], Set<String>) {
        await withTaskGroup(of: (String, [Match])?.self) { g in
            var r: [Match] = [], noms = Set<String>()
            for l in ligues {
                g.addTask {
                    if l.discipline == .moteur { return await json(l, "\(jour(-1))-\(jour(l.jours))").map { (l.nom, Calendrier.lire($0, l)) } }
                    // Le jour du match est compté à l'heure américaine : la veille complète les matchs de la nuit.
                    guard let premier = await json(l, jour(0)) else { return nil }
                    var m = Calendrier.lire(premier, l)
                    let connus = Calendrier.jours(premier)
                    let reste = (jourSeul ? [-1] : [-1] + Array(1...l.jours)).map(jour).filter { connus?.contains($0) ?? true }
                    for d in reste { if let j = await json(l, d) { m += Calendrier.lire(j, l) } }
                    return (l.nom, m)
                }
            }
            for await x in g { if let x { noms.insert(x.0); r += x.1 } }
            return (r, noms)
        }
    }

    // MARK: chaînes

    func chaines(_ x: Match) -> [Poste] { possibles[x.id] ?? [] }
    private func ranger() {
        var r: [String: [Poste]] = [:]
        for x in matchs {
            let l = Diffuseur.pour(x).flatMap { parDiffuseur[$0.nom + $0.motifs.count.description] ?? [] }
            r[x.id] = trouvees[x.id].map { t in [t] + l.filter { $0.id != t.id } } ?? l
        }
        if r != possibles { possibles = r }
    }
    private func relier(_ m: Magasin) async {
        // L'accueil et l'onglet Sport peuvent le demander en même temps.
        guard !relie else { return }
        relie = true; defer { relie = false; ranger() }
        await m.attendreTout()
        if tailleCatalogue != m.vitrine.nbPostes {
            let postes = m.vitrine.tousPostes, cats = m.catalogue.categoriesDirect
            parDiffuseur = await Task.detached(priority: .utility) {
                let noms = Dictionary(cats.map { ($0.id, Diffuseur.normer($0.nom)) }, uniquingKeysWith: { a, _ in a })
                let prets = postes.filter(\.francais).map { (Diffuseur.normer($0.nom), $0) }
                var r: [String: [Poste]] = [:]
                for d in Diffuseur.droits.values.flatMap({ $0 }) { let k = d.nom + d.motifs.count.description; if r[k] == nil { r[k] = d.chaines(prets, noms) } }
                return r
            }.value
            tailleCatalogue = m.vitrine.nbPostes
        }
        ranger()
        // Le programme départage les chaînes d'un même diffuseur, pour les matchs proches seulement.
        // Avec la grille complète, la recherche est immédiate : tous les matchs à venir, toutes les chaînes possibles.
        let complet = m.guideDate != nil && !m.demo
        if m.guideDate != guideVu { guideVu = m.guideDate; verifies = [] }
        let limite = Date.now.addingTimeInterval(complet ? 7 * 86400 : 10800)
        let proches = matchs.filter { ($0.enCours() || ($0.debut > .now && $0.debut < limite)) && trouvees[$0.id] == nil && !verifies.contains($0.id) }.prefix(complet ? 150 : 12)
        var essais = 0
        for x in proches {
            for p in chaines(x).prefix(complet ? 20 : 5) {
                if Task.isCancelled { return }
                var l = complet ? await m.programmesLocaux(p, de: x.debut.addingTimeInterval(-4500), a: x.debut.addingTimeInterval(3600)) : nil
                // Sans grille locale pour cette chaîne, on interroge le serveur, pour les matchs proches seulement.
                if l == nil, x.debut < .now.addingTimeInterval(10800), essais < 40 { essais += 1; l = await m.programmes(p) }
                if (l ?? []).contains(where: { Diffuseur.annonce($0, x) }) { trouvees[x.id] = p; break }
            }
            if !complet || m.infos != nil { verifies.insert(x.id) }
        }
    }

    private static var demo: [Match] {
        let h = Calendar.current.dateInterval(of: .hour, for: .now)!.start
        return [Match(id: "d1", debut: h.addingTimeInterval(-1800), discipline: .foot, competition: "Ligue 1", domicile: "Port-Clair", exterieur: "Valmont", titre: "Port-Clair – Valmont", etat: .direct, scoreDomicile: 2, scoreExterieur: 1, horloge: "67'"),
                Match(id: "d2", debut: h.addingTimeInterval(5400), discipline: .foot, competition: "Ligue des champions", domicile: "Rivebelle", exterieur: "Nordhaven", titre: "Rivebelle – Nordhaven", etat: .avenir),
                Match(id: "d3", debut: h.addingTimeInterval(9000), discipline: .rugby, competition: "Top 14", domicile: "Castelnau", exterieur: "Montferran", titre: "Castelnau – Montferran", etat: .avenir),
                Match(id: "d4", debut: h.addingTimeInterval(86400), discipline: .basket, competition: "NBA", domicile: "Harbor", exterieur: "Summit", titre: "Harbor – Summit", etat: .avenir),
                Match(id: "d5", debut: h.addingTimeInterval(90000), discipline: .moteur, competition: "Formule 1", domicile: "", exterieur: "", titre: "GP du Littoral · Qualifications", etat: .avenir)]
    }
}
