import Foundation

struct Rayon<T: Identifiable & Hashable & Sendable>: Identifiable, Hashable, Sendable {
    let categorie: Categorie
    let elements: [T]
    var id: String { categorie.id }
}

/// Tout ce que le serveur propose, tel qu'il est gardé sur l'iPhone (aucun identifiant dedans).
struct Catalogue: Codable, Sendable {
    var categoriesDirect: [Categorie] = []
    var categoriesFilms: [Categorie] = []
    var categoriesSeries: [Categorie] = []
    var postes: [Poste] = []
    var films: [Film] = []
    var series: [Serie] = []
    var date = Date.distantPast
}

/// Ce que l'appli affiche : préparé hors de l'écran pour rester fluide avec des dizaines de milliers de titres.
struct Vitrine: Sendable {
    /// Change à chaque préparation : sert à savoir quand refaire un tri.
    var numero = 0
    var direct: [Rayon<Poste>] = []
    var films: [Rayon<Film>] = []
    var series: [Rayon<Serie>] = []
    var filmsRecents: [Film] = []
    var seriesRecentes: [Serie] = []
    var filmsNotes: [Film] = []
    var seriesNotees: [Serie] = []
    var une: [Oeuvre] = []
    var tousPostes: [Poste] = []
    var tousFilms: [Film] = []
    var toutesSeries: [Serie] = []
    var filmParTmdb: [Int: Film] = [:]
    var serieParTmdb: [Int: Serie] = [:]
    var nbPostes = 0, nbFilms = 0, nbSeries = 0
    var posteParChaine: [Int: Poste] = [:]
    var filmParId: [Int: Film] = [:]
    /// Chaîne affichée pour chaque nom de la grille complète.
    var posteParEpg: [String: Poste] = [:]
    var serieParId: [Int: Serie] = [:]

    static func cle(_ type: String, _ id: String) -> String { type + ":" + id }

    static func preparer(_ c: Catalogue, masquees: Set<String>, adulte: Bool) -> Vitrine {
        var v = Vitrine()
        func garder(_ l: [Categorie], _ type: String) -> [Categorie] { l.filter { !masquees.contains(cle(type, $0.id)) && (adulte || !$0.estAdulte) } }
        func ranger<T, L: Sequence<String>>(_ elements: [T], _ categories: [Categorie], _ cats: (T) -> L) -> [Rayon<T>] {
            var paquets: [String: [T]] = [:]
            for e in elements { for k in cats(e) { paquets[k, default: []].append(e) } }
            return categories.compactMap { k in paquets[k.id].map { Rayon(categorie: Categorie(id: k.id, nom: k.nomCourt), elements: $0) } }
        }
        v.direct = ranger(c.postes, garder(c.categoriesDirect, "direct"), \.categories)
        // Les nouveautés d'abord dans chaque rayon.
        v.films = ranger(c.films.sorted { $0.ajout > $1.ajout }, garder(c.categoriesFilms, "films"), \.categories)
        v.series = ranger(c.series.sorted { $0.ajout > $1.ajout }, garder(c.categoriesSeries, "series"), \.categories)
        func uniques<T: Identifiable>(_ l: [Rayon<T>]) -> [T] { var vus = Set<T.ID>(); return l.flatMap { $0.elements.filter { vus.insert($0.id).inserted } } }
        let films = uniques(v.films), series = uniques(v.series)
        v.tousFilms = films.sorted { $0.ajout > $1.ajout }; v.toutesSeries = series.sorted { $0.ajout > $1.ajout }; v.tousPostes = uniques(v.direct)
        v.nbPostes = v.tousPostes.count; v.nbFilms = films.count; v.nbSeries = series.count
        v.filmsRecents = sansDoublon(films.sorted { $0.ajout > $1.ajout }, 24, \.cle)
        v.seriesRecentes = sansDoublon(series.sorted { $0.ajout > $1.ajout }, 24, \.cle)
        // Un 10/10 isolé est presque toujours une note fantaisiste.
        v.filmsNotes = sansDoublon(films.filter { (7...9.6).contains($0.note ?? 0) && $0.affiche != nil }.sorted { ($0.note!, $0.ajout) > ($1.note!, $1.ajout) }, 24, \.cle)
        v.seriesNotees = sansDoublon(series.filter { (7...9.6).contains($0.note ?? 0) && $0.affiche != nil }.sorted { ($0.note!, $0.ajout) > ($1.note!, $1.ajout) }, 24, \.cle)
        let f = v.filmsRecents.prefix(12).filter { $0.affiche != nil }.prefix(4), s = v.seriesRecentes.prefix(12).filter { $0.affiche != nil }.prefix(3)
        for i in 0..<4 {
            if i < f.count { v.une.append(.film(f[f.startIndex + i])) }
            if i < s.count { v.une.append(.serie(s[s.startIndex + i])) }
        }
        for p in c.postes { for x in p.variantes { v.posteParChaine[x.id] = p } }
        for p in v.tousPostes { for x in p.variantes { if let e = x.epg, v.posteParEpg[e].map({ !$0.francais && p.francais }) ?? true { v.posteParEpg[e] = p } } }
        v.filmParId = Dictionary(c.films.flatMap { f in f.versions.map { ($0.id, f) } }, uniquingKeysWith: { a, _ in a })
        v.serieParId = Dictionary(c.series.flatMap { f in f.versions.map { ($0.id, f) } }, uniquingKeysWith: { a, _ in a })
        v.filmParTmdb = Dictionary(v.tousFilms.filter { $0.tmdb > 0 }.map { ($0.tmdb, $0) }, uniquingKeysWith: { a, _ in a })
        v.serieParTmdb = Dictionary(v.toutesSeries.filter { $0.tmdb > 0 }.map { ($0.tmdb, $0) }, uniquingKeysWith: { a, _ in a })
        return v
    }
    /// Le strict nécessaire pour afficher l'accueil tout de suite, avant de relire les listes complètes.
    func tranche(_ c: Catalogue, postes: [Int], films f: [Int], series s: [Int]) -> Catalogue {
        var r = Catalogue()
        r.categoriesDirect = c.categoriesDirect; r.categoriesFilms = c.categoriesFilms; r.categoriesSeries = c.categoriesSeries
        func garder<T: Identifiable>(_ l: [T]) -> [T] where T.ID == Int { var vus = Set<Int>(); return l.filter { vus.insert($0.id).inserted } }
        r.postes = garder(postes.compactMap { posteParChaine[$0] } + (direct.first?.elements.prefix(16) ?? []))
        let af = garder(filmsRecents + filmsNotes + films.prefix(6).flatMap { $0.elements.prefix(21) } + f.compactMap { filmParId[$0] })
        let ase = garder(seriesRecentes + seriesNotees + s.compactMap { serieParId[$0] })
        r.films = af; r.series = ase
        return r
    }
    private static func sansDoublon<T>(_ l: [T], _ max: Int, _ cle: (T) -> String) -> [T] {
        var vus = Set<String>(), r: [T] = []
        for x in l where vus.insert(cle(x)).inserted { r.append(x); if r.count == max { break } }
        return r
    }

    /// Un rayon, ou tout le catalogue du type demandé.
    func oeuvres(_ t: TypeContenu, _ rayon: String?) -> [Oeuvre] {
        switch t {
        case .films: (rayon == nil ? tousFilms : films.first { $0.id == rayon }?.elements ?? []).map(Oeuvre.film)
        case .series: (rayon == nil ? toutesSeries : series.first { $0.id == rayon }?.elements ?? []).map(Oeuvre.serie)
        case .direct: []
        }
    }

    struct Trouvailles: Sendable { var postes: [Poste] = [], films: [Film] = [], series: [Serie] = [], approche = false
        /// Tout ce qui correspond, au-delà de ce qui est rendu.
        var nbPostes = 0, nbFilms = 0, nbSeries = 0
        var vide: Bool { postes.isEmpty && films.isEmpty && series.isEmpty } }
    /// Chaque mot tapé doit commencer un mot du titre. Sans résultat, une ou deux fautes de frappe sont tolérées.
    func chercher(_ texte: String, max: Int = 60) -> Trouvailles {
        let r = texte.pourIndex, mots = r.split(separator: " ").map(String.init)
        guard !mots.isEmpty else { return Trouvailles() }
        func tri<T>(_ l: [T], _ cle: (T) -> String, _ devant: (T) -> Bool) -> ([T], Int) {
            let espaces = mots.map { " " + $0 }
            var paquets = [[T]](repeating: [], count: 6)
            for x in l {
                let c = cle(x)
                guard zip(mots, espaces).allSatisfy({ c.hasPrefix($0) || c.contains($1) }) else { continue }
                paquets[(c == r || c.hasPrefix(r + " ") ? 0 : c.hasPrefix(r) ? 1 : 2) * 2 + (devant(x) ? 0 : 1)].append(x)
            }
            return (Array(paquets.enumerated().flatMap { $0.offset < 2 ? $0.element.sorted { cle($0).count < cle($1).count } : $0.element }.prefix(max)), paquets.reduce(0) { $0 + $1.count })
        }
        let p = tri(tousPostes, \.cle, \.francais), f = tri(tousFilms, \.cle) { _ in true }, s = tri(toutesSeries, \.cle) { _ in true }
        var t = Trouvailles(postes: p.0, films: f.0, series: s.0, nbPostes: p.1, nbFilms: f.1, nbSeries: s.1)
        if t.vide, mots.contains(where: { $0.count >= 4 }) {
            func proche<T>(_ l: [T], _ cle: (T) -> String) -> [T] {
                l.compactMap { x in Fautes.cout(mots, cle(x)).map { (x, $0) } }.sorted { $0.1 < $1.1 }.prefix(20).map(\.0)
            }
            t = Trouvailles(postes: proche(tousPostes, \.cle), films: proche(tousFilms, \.cle), series: proche(toutesSeries, \.cle), approche: true)
            t.nbPostes = t.postes.count; t.nbFilms = t.films.count; t.nbSeries = t.series.count
        }
        return t
    }
}

/// « titanik » trouve « Titanic » : une faute de 4 à 7 lettres, deux au-delà.
enum Fautes {
    static func cout(_ mots: [String], _ cle: String) -> Int? {
        let titre = cle.split(separator: " ").map { Array($0.utf8) }
        var total = 0
        for m in mots {
            let a = Array(m.utf8), max = a.count < 4 ? 0 : a.count <= 7 ? 1 : 2
            var mieux = Int.max
            for t in titre where t.count + max >= a.count {
                if t.starts(with: a) { mieux = 0; break }
                if max > 0 { mieux = min(mieux, distance(a, t, max)) }
            }
            if mieux > max { return nil }
            total += mieux
        }
        return total
    }
    /// Distance entre le mot tapé et le meilleur début du mot du titre.
    private static func distance(_ a: [UInt8], _ b: [UInt8], _ max: Int) -> Int {
        let n = min(b.count, a.count + max)
        var avant = Array(0...n), ligne = avant
        for i in 1...a.count {
            ligne[0] = i
            var bas = i
            if n > 0 { for j in 1...n { ligne[j] = min(avant[j] + 1, ligne[j - 1] + 1, avant[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)); bas = min(bas, ligne[j]) } }
            if bas > max { return .max }
            swap(&avant, &ligne)
        }
        return avant.min() ?? .max
    }
}

enum TriOeuvres: String, CaseIterable, Sendable {
    case ajout = "Ajout récent", note = "Mieux notés", annee = "Plus récents", titre = "De A à Z"
    func appliquer(_ l: [Oeuvre]) -> [Oeuvre] {
        func n(_ o: Oeuvre) -> Double { let x = o.note ?? 0; return x > 9.6 ? 0 : x }
        return switch self {
        case .ajout: l
        case .note: l.sorted { n($0) > n($1) }
        case .annee: l.sorted { ($0.annee ?? 0) > ($1.annee ?? 0) }
        case .titre: l.sorted { $0.cle < $1.cle }
        }
    }
}

/// Ce qu'on garde d'une grille avant de la trier.
struct FiltreOeuvres: OptionSet, Hashable, Sendable {
    let rawValue: Int
    static let nonVus = FiltreOeuvres(rawValue: 1), quatreK = FiltreOeuvres(rawValue: 2), recents = FiltreOeuvres(rawValue: 4), notes = FiltreOeuvres(rawValue: 8)
    static let annee = Calendar.current.component(.year, from: .now) - 5
    func appliquer(_ l: [Oeuvre], vus: Set<String>) -> [Oeuvre] {
        guard !isEmpty else { return l }
        return l.filter { o in
            if contains(.nonVus), vus.contains(o.id) { return false }
            if contains(.quatreK), !o.versions.contains(where: { $0.poids == 4 }) { return false }
            if contains(.recents), (o.annee ?? 0) < Self.annee { return false }
            if contains(.notes), !(7...9.6).contains(o.note ?? 0) { return false }
            return true
        }
    }
}

/// Film ou série, pour les écrans qui montrent les deux.
enum Oeuvre: Identifiable, Hashable, Sendable {
    case film(Film), serie(Serie)
    var id: String { switch self { case .film(let f): f.cleListe; case .serie(let s): s.cleListe } }
    var titre: String { switch self { case .film(let f): f.titre; case .serie(let s): s.titre } }
    var cle: String { switch self { case .film(let f): f.cle; case .serie(let s): s.cle } }
    var affiche: String? { switch self { case .film(let f): f.affiche; case .serie(let s): s.affiche } }
    var annee: Int? { switch self { case .film(let f): f.annee; case .serie(let s): s.annee } }
    var note: Double? { switch self { case .film(let f): f.note; case .serie(let s): s.note } }
    var graine: Int { switch self { case .film(let f): f.id; case .serie(let s): s.id &+ 7 } }
    var versions: [Version] { switch self { case .film(let f): f.versions; case .serie(let s): s.versions } }
    var tmdb: Tmdb.Ref? { switch self { case .film(let f): f.tmdb > 0 ? Tmdb.Ref(serie: false, id: f.tmdb) : nil; case .serie(let s): s.tmdb > 0 ? Tmdb.Ref(serie: true, id: s.tmdb) : nil } }
    var estSerie: Bool { if case .serie = self { true } else { false } }
}
