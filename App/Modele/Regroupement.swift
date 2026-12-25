import Foundation

struct Motif: @unchecked Sendable {
    let r: NSRegularExpression
    init(_ m: String, casse: Bool = true) { r = try! NSRegularExpression(pattern: m, options: casse ? [] : .caseInsensitive) }
    private func tout(_ s: String) -> NSRange { NSRange(location: 0, length: s.utf16.count) }
    func dans(_ s: String) -> Bool { r.firstMatch(in: s, range: tout(s)) != nil }
    func remplacer(_ s: String, _ par: String) -> String { r.stringByReplacingMatches(in: s, range: tout(s), withTemplate: par) }
    /// Groupes de la première correspondance ; un groupe absent est vide.
    func groupes(_ s: String) -> [String]? {
        guard let m = r.firstMatch(in: s, range: tout(s)) else { return nil }
        let n = s as NSString
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : n.substring(with: m.range(at: $0)) }
    }
}

/// Réunit les doublons d'un même titre (chaîne, film, série) sous une seule carte.
/// Règles reprises d'Aura TV (Android) :
/// « |FR| TF1 FHD+ (Version Longue) », « Avengers : Endgame (MULTI) FHD 2019 », « |IMAX UHD| Aquaman (2018) »…
enum Regroupement {
    private static let avant = #"(?<![\p{L}\p{N}])"#, apres = #"(?![\p{L}\p{N}])"#
    private static let mots = #"fhd\+\+|fhd\+|hd\+|4k\+|uhd\+|4k|uhd|2160p|1080p|1080i|720p|576p|480p|fhd|full ?hd|hd|sd|hq|lq|hdr10\+|hdr10|hdr|dolby vision|dv|hevc|h\.?265|x265|h\.?264|x264|10 ?bit|multi|vf|vff|vfq|vfi|vo|vost|vostfr|vostf|vosta|subfrench|truefrench|true fr|french|fr|eng|english|dubbed|blu-?ray|brrip|bdrip|webrip|web-?dl|hdtv|dvdrip|hdrip|hdlight|low|bkp|backup|remux|imax|3d|extended|unrated|director's cut|atmos|ddp5\.1|5\.1|7\.1|aac|ac3|dts"#
    private static let marques = Motif(avant + "(?:" + mots + ")" + apres, casse: false)
    private static let an = Motif(#"(?<!\d)(?:19|20)\d{2}(?!\d)"#)
    /// « |FR| », « FR| », « FR - », « FR: ». En majuscules : « Kin : le commencement » n'est pas un pays.
    private static let prefixe = Motif(#"^\s*\|?\s*([A-Za-z]{2,3})\s*\|\s*|^\s*([A-Z]{2,3})\s*(?:-\s|:)\s*"#)
    private static let bloc = Motif(#"^\s*\|([^|]{2,20})\|\s*"#)
    private static let parentheses = Motif(#"[\[\(\{][^\]\)\}]*[\]\)\}]"#)
    private static let autres = Motif(#"[^\p{L}\p{N}+]+"#)
    private static let bords = Motif(#"^[\s\-_:|.]+|[\s\-_:|.]+$"#)
    private static let espaces = Motif(#"\s{2,}"#)
    private static let decor = Motif(#"[▀▄█■●◆═━]|^\s*[#=\-*•_]{2,}"#)

    static func estSeparateur(_ nom: String) -> Bool { decor.dans(nom) }
    static func pays(_ nom: String) -> String? {
        guard let g = prefixe.groupes(nom) else { return nil }
        let p = (g[1].isEmpty ? g[2] : g[1]).uppercased()
        return p.isEmpty ? nil : p
    }
    private static func nu(_ nom: String) -> String {
        var s = prefixe.remplacer(nom, "")
        s = bloc.remplacer(s, " ")
        s = parentheses.remplacer(s, " ")
        return marques.remplacer(s, " ")
    }
    static func annee(_ nom: String) -> Int? { an.groupes(nom).flatMap { Int($0[0]) } }

    /// Titre propre, année à part. Un titre fait seulement d'une année (« 1917 ») reste un titre.
    static func titre(_ nom: String) -> (titre: String, annee: Int?) {
        let brut = nu(nom)
        var s = espaces.remplacer(bords.remplacer(an.remplacer(brut, " "), ""), " ").trimmingCharacters(in: .whitespaces)
        var a = annee(nom)
        if s.isEmpty { s = espaces.remplacer(bords.remplacer(brut, ""), " ").trimmingCharacters(in: .whitespaces); a = nil }
        return s.isEmpty ? (nom.trimmingCharacters(in: .whitespaces), nil) : (s, a)
    }
    /// Pour une chaîne, l'année fait partie du nom et le pays étranger s'affiche.
    static func chaine(_ nom: String) -> (nom: String, groupe: String) {
        var s = espaces.remplacer(bords.remplacer(nu(nom.replacingOccurrences(of: "_", with: " ")), ""), " ").trimmingCharacters(in: .whitespaces)
        if s.isEmpty { s = nom.trimmingCharacters(in: .whitespaces) }
        let p = pays(nom) ?? bloc.groupes(nom)?[1].trimmingCharacters(in: .whitespaces) ?? ""
        return (p.isEmpty || p == "FR" ? s : "\(s) · \(p)", p.lowercased() + "|" + cleChaine(s))
    }
    /// « Canal+ » et « Canal » sont deux chaînes : le plus est gardé.
    static func cleChaine(_ s: String) -> String { autres.remplacer(s.pourRecherche, " ").trimmingCharacters(in: .whitespaces) }

    // MARK: qualité et langue

    private static let rangs: [(Motif, Int)] = [(#"fhd|full ?hd|1080[pi]"#, 5), (#"4k|uhd|2160p|dolby vision|hdr10\+|hdr10|hdr"#, 4), (#"hd|720p|hq"#, 2), (#"sd|576p|480p|lq|low"#, 1)]
        .map { (Motif(avant + "(?:" + $0.0 + ")" + apres, casse: false), $0.1) }
    private static let plus = Motif(avant + #"(?:fhd|hd|4k|uhd)(\++)"#, casse: false)
    private static let codec = Motif(#"hdr|dolby vision|hevc|h\.?265|x265|imax"#, casse: false)
    private static let francais = Motif(avant + "(?:vf|vff|vfq|french|truefrench|multi)" + apres, casse: false)
    private static let secours = Motif(avant + "(?:bkp|backup)" + apres, casse: false)
    private static let relief = Motif(avant + "3d" + apres, casse: false)

    private static func niveau(_ s: String) -> Int { rangs.lazy.filter { $0.0.dans(s) }.map(\.1).max() ?? 0 }
    /// Poids du flux : 4K 4, FHD 3, HD 2, SD 1, inconnu 0.
    static func poids(_ nom: String, _ categorie: String) -> Int {
        let n = niveau(nom), q = n > 0 ? n : niveau(categorie)
        return q == 5 ? 3 : q
    }
    static func qualite(_ poids: Int) -> String? { [4: "4K", 3: "FHD", 2: "HD", 1: "SD"][poids] }
    /// FHD avant 4K, plus lourde et moins fiable ; les flux de secours et la 3D passent après.
    static func rang(_ nom: String, _ categorie: String) -> Int {
        let n = niveau(nom), tout = nom + " " + categorie
        var s = (n > 0 ? n : niveau(categorie)) * 10
        if let g = plus.groupes(nom) { s += g[1].count }
        if codec.dans(tout) { s += 1 }
        if francais.dans(tout) { s += 5 }
        if secours.dans(nom) { s -= 3 }
        if relief.dans(tout) { s -= 20 }
        return s
    }
    private static let crochets = Motif(#"[\[\]\(\)\{\}|]"#), points = Motif(#"(\s*·\s*)+"#)
    /// Ce qui distingue une version : « FHD+ · Version Longue », « 4K HDR », « MULTI · FHD ».
    static func etiquette(_ nom: String, _ titre: String, _ categorie: String) -> String {
        var r = prefixe.remplacer(nom, "")
        if let x = r.range(of: titre, options: [.caseInsensitive, .diacriticInsensitive]) { r.replaceSubrange(x, with: " ") }
        r = points.remplacer(crochets.remplacer(an.remplacer(r, " "), " · "), " · ")
        r = espaces.remplacer(r, " ").trimmingCharacters(in: CharacterSet(charactersIn: " ·-:."))
        return r.isEmpty ? qualite(poids(nom, categorie)) ?? "Standard" : r
    }
    private static let details: [(Motif, String)] = [(#"hdr|dolby vision"#, "HDR"), (#"hevc|h\.?265|x265"#, "HEVC"), (#"50\s*fps"#, "50 images/s"), (#"bkp|backup"#, "secours"), (#"low"#, "léger")]
        .map { (Motif(avant + "(?:" + $0.0 + ")" + apres, casse: false), $0.1) }
    /// Nom clair d'une qualité, le même pour toutes les chaînes.
    static func libelle(_ nom: String, _ poids: Int) -> String {
        let base = [4: "4K", 3: "Full HD", 2: "HD", 1: "SD"][poids] ?? "Standard", p = plus.groupes(nom)?[1] ?? ""
        return ([p.isEmpty ? base : base + " " + p] + details.filter { $0.0.dans(nom) }.map(\.1)).joined(separator: " · ")
    }
    private static let langues: [(String, Motif)] = [("VOSTFR", "vostfr|vostf|vost|subfrench"), ("MULTI", "multi"), ("Français", "vf|vff|vfq|vfi|truefrench|true fr|french|fr"), ("Anglais", "eng|english|vo|vosta")]
        .map { ($0.0, Motif(avant + "(?:" + $0.1 + ")" + apres, casse: false)) }
    static func langue(_ nom: String, _ categorie: String) -> String? {
        if let l = langues.first(where: { $0.1.dans(nom) }) { return l.0 }
        if let p = pays(nom) { return p == "FR" ? "Français" : ["EN", "UK", "US"].contains(p) ? "Anglais" : nil }
        return langues.first { $0.1.dans(categorie) }?.0
    }
    /// À langue égale, l'ordre des versions (la qualité) est gardé.
    static func preferer<T>(_ l: [T], _ langue: (T) -> String?, choix: String) -> [T] {
        // Une version MULTI contient le français et l'original : la qualité les départage alors des versions simples.
        func ordre(_ l: String?) -> Int {
            if choix == "vo" { return l == "MULTI" || l == "VOSTFR" || l == "Anglais" ? 0 : l == nil ? 1 : 2 }
            return l == "MULTI" || l == "Français" ? 0 : l == nil ? 1 : l == "VOSTFR" ? 2 : 3
        }
        return l.enumerated().sorted { (ordre(langue($0.element)), $0.offset) < (ordre(langue($1.element)), $1.offset) }.map(\.element)
    }

    // MARK: catégories

    private static let qualiteCategorie = Motif(avant + #"(?:full\s*hd|fhd\+*|uhd|4k|hd\+*|sd|hevc|h265|hdr|low|50\s*fps)"# + apres, casse: false)
    private static let separateurs = Motif("[|/&]+"), videes = Motif(#"\(\s*\)"#), horsMot = Motif(#"[^\p{L}\p{N}()+ ]"#), blancs = Motif(#"\s+"#)
    /// « FR TNT SD (FRANCE) », « FR TNT HD (France) » et « FR TNT FHD / 4K (France) » ont la même clé.
    static func cleCategorie(_ n: String) -> String {
        let s = videes.remplacer(separateurs.remplacer(qualiteCategorie.remplacer(n.lowercased(), " "), " "), " ")
        return blancs.remplacer(horsMot.remplacer(s, " "), " ").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "( ", with: "(").replacingOccurrences(of: " )", with: ")")
    }
    private static func titreCategorie(_ n: String) -> String {
        let s = videes.remplacer(separateurs.remplacer(qualiteCategorie.remplacer(n, " "), " "), " ")
        return blancs.remplacer(s, " ").trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "( ", with: "(").replacingOccurrences(of: " )", with: ")")
    }
    /// Une catégorie qui ne diffère d'une autre que par la qualité est fusionnée avec elle ; `vers` relie les anciennes à la nouvelle.
    static func fusionner(_ l: [Categorie]) -> (categories: [Categorie], vers: [String: String]) {
        var ordre: [String] = [], paquets: [String: [Categorie]] = [:], vers: [String: String] = [:]
        for c in l { let k = cleCategorie(c.nom); if paquets[k] == nil { ordre.append(k) }; paquets[k, default: []].append(c) }
        let r = ordre.map { k -> Categorie in
            let g = paquets[k]!
            for c in g { vers[c.id] = g[0].id }
            guard g.count > 1 else { return g[0] }
            return Categorie(id: g[0].id, nom: titreCategorie((g.first { $0.nom != $0.nom.uppercased() } ?? g[0]).nom))
        }
        return (r, vers)
    }

    // MARK: versions d'un même film

    /// Même titre et même année, même identifiant TMDB, ou titre sans année quand une seule année existe.
    /// Deux films du même nom sortis à des années différentes restent séparés.
    static func versions<T>(_ l: [T], cle: (T) -> (titre: String, annee: Int?), tmdb: (T) -> Int) -> [[T]] {
        typealias K = CleVersion
        var ordre: [K] = [], paquets: [K: [T]] = [:], parent: [K: K] = [:]
        for x in l { let c = cle(x), k = K(titre: c.titre, annee: c.annee); if paquets[k] == nil { ordre.append(k) }; paquets[k, default: []].append(x) }
        func racine(_ k: K) -> K { var x = k; while let p = parent[x] { x = p }; return x }
        func unir(_ a: K, _ b: K) { let x = racine(a), y = racine(b); if x != y { parent[y] = x } }
        func ids(_ k: K) -> Set<Int> { Set(paquets[k]!.map(tmdb).filter { $0 > 0 }) }
        var parTmdb: [Int: K] = [:]
        for k in ordre { for i in ids(k) {
            if let p = parTmdb[i] { if p.annee == nil || k.annee == nil || p.annee == k.annee { unir(p, k) } } else { parTmdb[i] = k }
        } }
        var dates: [String: [K]] = [:]
        for k in ordre where k.annee != nil { dates[k.titre, default: []].append(k) }
        for k in ordre where k.annee == nil {
            guard let c = dates[k.titre], c.count == 1 else { continue }
            let a = ids(k), b = ids(c[0])
            if !a.isEmpty, !b.isEmpty, a.isDisjoint(with: b) { continue }
            unir(c[0], k)
        }
        var sortie: [K: [T]] = [:], rang: [K] = []
        for k in ordre { let r = racine(k); if sortie[r] == nil { rang.append(r) }; sortie[r, default: []] += paquets[k]! }
        return rang.map { sortie[$0]! }
    }
}

struct CleVersion: Hashable { let titre: String; let annee: Int? }

/// Décide quand changer de qualité en direct : descendre avant que l'image s'arrête, remonter prudemment. Repris d'Aura TV.
struct AutoQualite {
    enum Decision { case rester, descendre, monter }
    private(set) var attente = 180.0
    private var bascule: Double, montee = -1e9, coupures: [Double] = [], debutCoupure: Double?, basse: Double?, lance = false
    init(_ t: Double) { bascule = t }

    mutating func pret(_ t: Double) { if let d = debutCoupure, t - d > 2.5 { coupures.append(t) }; debutCoupure = nil; lance = true }
    mutating func tampon(_ t: Double) { if lance, debutCoupure == nil { coupures.append(t); debutCoupure = t } }
    /// `palier` 0 est le plus lourd ; `reserve` est l'avance d'image en secondes, inconnue avec VLC.
    mutating func seconde(_ t: Double, palier: Int, paliers: Int, plafond: Int, lecture: Bool, reserve: Double?) -> Decision {
        coupures.removeAll { t - $0 > 60 }
        basse = lecture && (reserve.map { $0 > 0 && $0 < 0.9 } ?? false) ? basse ?? t : nil
        let peine = coupures.count >= 2 || debutCoupure.map { t - $0 > 2.5 } ?? false || basse.map { t - $0 > 2 } ?? false
        if peine, palier < paliers - 1, t - bascule > 8 {
            if t - montee < 90 { attente = min(attente * 2, 1200) }
            changer(t); return .descendre
        }
        if palier > plafond, coupures.isEmpty, debutCoupure == nil, t - bascule > attente, lecture, reserve ?? 5 > 2 { montee = t; changer(t); return .monter }
        return .rester
    }
    private mutating func changer(_ t: Double) { bascule = t; coupures = []; debutCoupure = nil; basse = nil; lance = false }
}
