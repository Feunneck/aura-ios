import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum ErreurAura: LocalizedError, Equatable {
    case identifiants, compteInactif(String), serveur(Int), reponse, reseau(String)

    var errorDescription: String? {
        switch self {
        case .identifiants: "Le serveur refuse ces identifiants. Vérifie le nom d'utilisateur et le mot de passe."
        case .compteInactif(let etat): etat.lowercased() == "expired" ? "Ton abonnement est arrivé à son terme." : "Ton fournisseur a désactivé ce compte (état : \(etat))."
        case .serveur(let code): "Le serveur répond avec l'erreur \(code)."
        case .reponse: "Ce serveur ne répond pas comme un serveur Xtream. Vérifie l'adresse et le port."
        case .reseau(let detail): "Serveur injoignable. \(detail)"
        }
    }
}

/// D'où viennent les contenus : un vrai compte Xtream ou la démonstration.
protocol Source: Sendable {
    func infos() async throws -> InfosCompte
    func categories(_ type: TypeContenu) async throws -> [Categorie]
    func chaines() async throws -> [Chaine]
    func films(_ categories: [Categorie]) async throws -> [Film]
    func series(_ categories: [Categorie]) async throws -> [Serie]
    /// Les prochains programmes, ou toute la grille avec ce qui est rejouable. nil : le serveur n'a pas répondu.
    func programmes(_ chaine: Chaine, complet: Bool) async -> [Programme]?
    func details(film: Version) async throws -> Details
    func details(serie: Version) async throws -> Details
    func flux(_ c: Cible) -> [Flux]
    /// La grille de toutes les chaînes, au format XMLTV.
    func grilleComplete() -> URL?
}

enum TypeContenu: String, Sendable, CaseIterable { case direct, films, series }

enum Cible: Sendable {
    case chaine(Chaine), film(Version), episode(Episode), rediffusion(Chaine, Programme)
}

/// Une façon de lire un contenu. L'appli les essaie dans l'ordre jusqu'à ce que l'une fonctionne.
struct Flux: Hashable, Sendable {
    enum Moteur: Sendable { case natif, vlc }
    enum Format: Sendable { case hls, ts, mp4, mkv, autre }
    let url: URL
    let moteur: Moteur
    let format: Format
    var qualite: String?
    var chaine: Int?

    static func format(_ ext: String) -> Format {
        switch ext.lowercased() { case "m3u8": .hls; case "ts": .ts; case "mp4", "m4v", "mov": .mp4; case "mkv", "webm": .mkv; default: .autre }
    }
}

struct SourceXtream: Source {
    let compte: Compte
    private static let session: URLSession = {
        // Session éphémère : les identifiants, présents dans les adresses, ne sont pas écrits dans un cache.
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 40
        c.httpMaximumConnectionsPerHost = 4
        c.httpAdditionalHeaders = ["User-Agent": "Aura/0.5 (iPhone)"]
        return URLSession(configuration: c)
    }()

    func grilleComplete() -> URL? {
        let u = adresse(nil).absoluteString
        return URL(string: u.replacingOccurrences(of: "player_api.php", with: "xmltv.php"))
    }
    func adresse(_ action: String?, _ plus: [String: String] = [:]) -> URL {
        var c = URLComponents(url: compte.serveur.appendingPathComponent("player_api.php"), resolvingAgainstBaseURL: false)!
        var q = [URLQueryItem(name: "username", value: compte.utilisateur), URLQueryItem(name: "password", value: compte.motDePasse)]
        if let action { q.append(URLQueryItem(name: "action", value: action)) }
        q += plus.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        c.queryItems = q
        // « + » est lu comme une espace par beaucoup de serveurs.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url!
    }

    private func lire(_ action: String?, _ plus: [String: String] = [:]) async throws -> Any {
        let donnees: Data, reponse: URLResponse
        do { (donnees, reponse) = try await Self.session.data(from: adresse(action, plus)) }
        catch is CancellationError { throw CancellationError() }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch { throw ErreurAura.reseau(error.localizedDescription) }
        let code = (reponse as? HTTPURLResponse)?.statusCode ?? 200
        if code == 401 || code == 403 { throw ErreurAura.identifiants }
        guard (200..<300).contains(code) else { throw ErreurAura.serveur(code) }
        guard let json = try? JSONSerialization.jsonObject(with: donnees, options: .fragmentsAllowed) else { throw ErreurAura.reponse }
        return json
    }

    func infos() async throws -> InfosCompte { try Lecture.infos(await lire(nil)) }
    func categories(_ type: TypeContenu) async throws -> [Categorie] {
        let action = switch type { case .direct: "get_live_categories"; case .films: "get_vod_categories"; case .series: "get_series_categories" }
        return try Lecture.categories(await lire(action))
    }
    func chaines() async throws -> [Chaine] { try Lecture.chaines(await lire("get_live_streams")) }
    func films(_ c: [Categorie]) async throws -> [Film] { try Lecture.films(await lire("get_vod_streams"), c) }
    func series(_ c: [Categorie]) async throws -> [Serie] { try Lecture.series(await lire("get_series"), c) }
    func programmes(_ chaine: Chaine, complet: Bool) async -> [Programme]? {
        let json = complet ? try? await lire("get_simple_data_table", ["stream_id": "\(chaine.id)"])
                           : try? await lire("get_short_epg", ["stream_id": "\(chaine.id)", "limit": "30"])
        return json.map(Lecture.programmes)
    }
    func details(film: Version) async throws -> Details { Lecture.details(reponse: try await lire("get_vod_info", ["vod_id": "\(film.id)"])) }
    func details(serie: Version) async throws -> Details { Lecture.details(reponse: try await lire("get_series_info", ["series_id": "\(serie.id)"])) }

    private func chemin(_ morceaux: String...) -> URL {
        morceaux.reduce(compte.serveur) { $0.appendingPathComponent($1) }
    }
    func flux(_ c: Cible) -> [Flux] {
        let u = compte.utilisateur, m = compte.motDePasse
        switch c {
        case .chaine(let c):
            return [Flux(url: chemin("live", u, m, "\(c.id).m3u8"), moteur: .natif, format: .hls, qualite: c.qualite, chaine: c.id),
                    Flux(url: chemin("live", u, m, "\(c.id).ts"), moteur: .vlc, format: .ts, qualite: c.qualite, chaine: c.id)]
        case .rediffusion(let c, let p):
            guard let d = Lecture.debutRediffusion(p) else { return [] }
            return [Flux(url: chemin("timeshift", u, m, "\(p.minutes)", d, "\(c.id).m3u8"), moteur: .natif, format: .hls, qualite: c.qualite, chaine: c.id),
                    Flux(url: chemin("timeshift", u, m, "\(p.minutes)", d, "\(c.id).ts"), moteur: .vlc, format: .ts, qualite: c.qualite, chaine: c.id)]
        case .film(let v): return fichier("movie", v.id, v.format)
        case .episode(let e): return fichier("series", e.id, e.format)
        }
    }
    private func fichier(_ dossier: String, _ id: Int, _ ext: String) -> [Flux] {
        let url = chemin(dossier, compte.utilisateur, compte.motDePasse, "\(id).\(ext)"), f = Flux.format(ext)
        let vlc = Flux(url: url, moteur: .vlc, format: f)
        return f == .mp4 || f == .hls ? [Flux(url: url, moteur: .natif, format: f), vlc] : [vlc]
    }
}

/// Lecture tolérante : selon les serveurs, un même champ arrive en texte, en nombre ou vide.
enum Lecture {
    static func texte(_ v: Any?) -> String? {
        if let s = v as? String { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty || t == "null" ? nil : t }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }
    static func entier(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } }
    static func decimal(_ v: Any?) -> Double? {
        let d = (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap { Double($0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
        return d.flatMap { $0 > 0 && $0.isFinite ? $0 : nil }
    }
    static func image(_ v: Any?) -> String? {
        let s = texte(v) ?? (v as? [Any])?.lazy.compactMap { texte($0) }.first
        return s.flatMap { $0.lowercased().hasPrefix("http") ? $0 : nil }
    }
    static func annee(_ v: Any?) -> Int? { texte(v).flatMap { Int($0.prefix(4)) }.flatMap { (1900...2100).contains($0) ? $0 : nil } }

    static func infos(_ json: Any) throws -> InfosCompte {
        guard let racine = json as? [String: Any], let u = racine["user_info"] as? [String: Any] else { throw ErreurAura.reponse }
        guard entier(u["auth"]) != 0 else { throw ErreurAura.identifiants }
        if let etat = texte(u["status"]), etat.lowercased() != "active" { throw ErreurAura.compteInactif(etat) }
        return InfosCompte(expiration: entier(u["exp_date"]).flatMap { $0 <= 0 ? nil : Date(timeIntervalSince1970: Double($0)) },
                           connexionsMax: entier(u["max_connections"]), connexionsActives: entier(u["active_cons"]),
                           formats: (u["allowed_output_formats"] as? [Any])?.compactMap { texte($0)?.lowercased() } ?? [],
                           fuseau: texte((racine["server_info"] as? [String: Any])?["timezone"]))
    }
    private static func liste(_ json: Any) throws -> [[String: Any]] {
        if let l = json as? [Any] { return l.compactMap { $0 as? [String: Any] } }
        if let d = json as? [String: Any], d["user_info"] == nil { return d.values.compactMap { $0 as? [String: Any] } }
        // Un compte refusé ou terminé répond par sa fiche au lieu de la liste : on dit laquelle des deux.
        _ = try infos(json)
        throw ErreurAura.reponse
    }
    static func categories(_ json: Any) throws -> [Categorie] {
        let l = try liste(json)
        return l.compactMap { (d: [String: Any]) -> Categorie? in
            guard let id = texte(d["category_id"]) else { return nil }
            return Categorie(id: id, nom: texte(d["category_name"]) ?? "Sans nom")
        }
    }
    static func chaines(_ json: Any) throws -> [Chaine] {
        var vus = Set<Int>()
        return try liste(json).compactMap { (d: [String: Any]) -> Chaine? in
            guard let id = entier(d["stream_id"]), vus.insert(id).inserted, let nom = texte(d["name"]) else { return nil }
            let jours: Int = entier(d["tv_archive"]) == 1 ? max(1, entier(d["tv_archive_duration"]) ?? 1) : 0
            if Regroupement.estSeparateur(nom) || texte(d["stream_type"])?.contains("radio") == true { return nil }
            return Chaine(id: id, nom: nom, logo: image(d["stream_icon"]), categorie: texte(d["category_id"]) ?? "", archive: jours, guide: texte(d["epg_channel_id"]) != nil, epg: texte(d["epg_channel_id"])?.lowercased())
        }
    }
    private static func noms(_ l: [Categorie]) -> [String: String] { Dictionary(l.map { ($0.id, $0.nom) }, uniquingKeysWith: { a, _ in a }) }
    /// Une entrée du serveur, avant regroupement.
    private struct Brut { let d: [String: Any]; let id: Int; let nom: String; let titre: String; let annee: Int?; let cat: String; let rang: Int; let tmdb: Int }
    private static func bruts(_ json: Any, _ champ: String, _ noms: [String: String]) throws -> [[Brut]] {
        var vus = Set<Int>()
        let l = try liste(json).compactMap { (d: [String: Any]) -> Brut? in
            guard let id = entier(d[champ]), vus.insert(id).inserted, let nom = texte(d["name"]) else { return nil }
            let (titre, an) = Regroupement.titre(nom), cat: String = texte(d["category_id"]) ?? ""
            let date: Int? = an ?? annee(d["year"]) ?? annee(d["releaseDate"]) ?? annee(d["release_date"])
            return Brut(d: d, id: id, nom: nom, titre: titre, annee: date, cat: cat, rang: Regroupement.rang(nom, noms[cat] ?? ""), tmdb: entier(d["tmdb"]) ?? entier(d["tmdb_id"]) ?? 0)
        }
        return Regroupement.versions(l, cle: { ($0.titre.pourIndex, $0.annee) }, tmdb: \.tmdb).map { g in g.sorted { ($0.rang, $1.id) > ($1.rang, $0.id) } }
    }
    private static func versions(_ g: [Brut], _ noms: [String: String]) -> [Version] {
        g.map { b in
            let c = noms[b.cat] ?? ""
            return Version(id: b.id, nom: Regroupement.etiquette(b.nom, b.titre, c), langue: Regroupement.langue(b.nom, c), poids: Regroupement.poids(b.nom, c), format: texte(b.d["container_extension"]) ?? "mp4", categorie: b.cat)
        }
    }
    static func films(_ json: Any, _ categories: [Categorie] = []) throws -> [Film] {
        let n = noms(categories)
        return try bruts(json, "stream_id", n).map { (g: [Brut]) -> Film in
            let b = g[0]
            return Film(titre: b.titre, cle: b.titre.pourIndex, annee: g.lazy.compactMap(\.annee).first, affiche: g.lazy.compactMap { image($0.d["stream_icon"]) }.first, note: g.lazy.compactMap { decimal($0.d["rating"]) }.first,
                        ajout: g.map { entier($0.d["added"]) ?? 0 }.max() ?? 0, tmdb: g.lazy.map(\.tmdb).first { $0 > 0 } ?? 0, versions: versions(g, n), bandeAnnonce: g.lazy.compactMap { texte($0.d["trailer"]) }.first)
        }
    }
    static func series(_ json: Any, _ categories: [Categorie] = []) throws -> [Serie] {
        let n = noms(categories)
        return try bruts(json, "series_id", n).map { (g: [Brut]) -> Serie in
            let b = g[0]
            func premier(_ k: String) -> String { g.lazy.compactMap { texte($0.d[k]) }.first ?? "" }
            return Serie(titre: b.titre, cle: b.titre.pourIndex, annee: g.lazy.compactMap(\.annee).first, affiche: g.lazy.compactMap { image($0.d["cover"]) }.first, fond: g.lazy.compactMap { image($0.d["backdrop_path"]) }.first,
                         note: g.lazy.compactMap { decimal($0.d["rating"]) }.first, ajout: g.map { entier($0.d["last_modified"]) ?? 0 }.max() ?? 0, tmdb: g.lazy.map(\.tmdb).first { $0 > 0 } ?? 0,
                         versions: versions(g, n), resume: premier("plot"), genre: premier("genre"), distribution: premier("cast"))
        }
    }
    /// Fiche d'un film ou d'une série ; les deux réponses se ressemblent.
    static func details(reponse json: Any) -> Details {
        let racine = json as? [String: Any] ?? [:], i = racine["info"] as? [String: Any] ?? [:]
        var d = Details()
        d.resume = texte(i["plot"]) ?? texte(i["description"]) ?? ""
        d.genre = texte(i["genre"]) ?? ""
        d.distribution = texte(i["cast"]) ?? texte(i["actors"]) ?? ""
        d.realisation = texte(i["director"]) ?? ""
        d.annee = annee(i["releasedate"]) ?? annee(i["releaseDate"]) ?? annee(i["release_date"])
        d.duree = duree(i)
        d.note = decimal(i["rating"])
        d.fond = image(i["backdrop_path"])
        d.affiche = image(i["movie_image"]) ?? image(i["cover_big"]) ?? image(i["cover"])
        d.bandeAnnonce = texte(i["youtube_trailer"])
        d.format = texte((racine["movie_data"] as? [String: Any])?["container_extension"])
        d.episodes = episodes(racine["episodes"])
        return d
    }
    private static func duree(_ i: [String: Any]) -> Int? {
        if let s = entier(i["duration_secs"]), s > 0 { return s }
        guard let t = texte(i["duration"]) else { return nil }
        let p = t.split(separator: ":").compactMap { Int($0) }
        let s: Int? = p.count == 3 ? p[0] * 3600 + p[1] * 60 + p[2] : p.count == 1 ? p[0] * 60 : nil
        return s.flatMap { $0 > 0 ? $0 : nil }
    }
    private static func episodes(_ v: Any?) -> [Episode] {
        var paquets: [(Int?, [Any])] = []
        if let d = v as? [String: Any] { for (k, l) in d { if let l = l as? [Any] { paquets.append((Int(k), l)) } } }
        else if let l = v as? [Any] { for x in l { if let sous = x as? [Any] { paquets.append((nil, sous)) } else { paquets.append((nil, [x])) } } }
        var vus = Set<Int>(), r: [Episode] = []
        for (saison, l) in paquets {
            for (rang, x) in l.enumerated() {
                guard let e = x as? [String: Any], let id = entier(e["id"]), vus.insert(id).inserted else { continue }
                let i = e["info"] as? [String: Any] ?? [:]
                let n: Int = entier(e["episode_num"]) ?? rang + 1
                let titre: String = titreEpisode(texte(e["title"]) ?? "", n)
                r.append(Episode(id: id, saison: entier(e["season"]) ?? saison ?? 1, numero: n, titre: titre, resume: texte(i["plot"]) ?? "",
                                 image: image(i["movie_image"]) ?? image(i["cover_big"]), duree: duree(i), format: texte(e["container_extension"]) ?? "mp4"))
            }
        }
        return r.sorted { ($0.saison, $0.numero) < ($1.saison, $1.numero) }
    }
    /// « Ma série - S01E02 - Le départ » devient « Le départ » ; sans titre propre, « Épisode 2 ».
    static func titreEpisode(_ t: String, _ n: Int) -> String {
        guard let r = t.range(of: #"S\d{1,2}\s*\.?\s*E\d{1,3}"#, options: [.regularExpression, .caseInsensitive]) else { return t.isEmpty ? "Épisode \(n)" : t }
        let fin = t[r.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " -:|."))
        return fin.isEmpty ? "Épisode \(n)" : fin
    }
    static func programmes(_ json: Any) -> [Programme] {
        guard let l = (json as? [String: Any])?["epg_listings"] as? [Any] else { return [] }
        var vus = Set<Int>()
        return l.compactMap { (x: Any) -> Programme? in
            guard let d = x as? [String: Any], let a = entier(d["start_timestamp"]), let b = entier(d["stop_timestamp"]), b > a else { return nil }
            let titre = decode(d["title"])
            guard !titre.isEmpty, vus.insert(a).inserted else { return nil }
            return Programme(titre: titre, resume: decode(d["description"]), debut: Date(timeIntervalSince1970: Double(a)), fin: Date(timeIntervalSince1970: Double(b)),
                             rejouable: entier(d["has_archive"]) == 1, debutServeur: texte(d["start"]))
        }.sorted { $0.debut < $1.debut }
    }
    /// L'heure du serveur, comme il l'écrit lui-même : « 2026-12-24 20:05:00 ».
    static func heureServeur(_ d: Date, _ fuseau: String) -> String? {
        guard let z = TimeZone(identifier: fuseau) else { return nil }
        var c = Calendar(identifier: .gregorian); c.timeZone = z
        let x = c.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d", x.year!, x.month!, x.day!, x.hour!, x.minute!, x.second!)
    }
    /// « 2026-12-24 20:05:00 » devient « 2026-12-24:20-05 ».
    static func debutRediffusion(_ p: Programme) -> String? {
        guard let s = p.debutServeur, s.count >= 16 else { return nil }
        let jour = s.prefix(10), heure = s.dropFirst(11).prefix(5).replacingOccurrences(of: ":", with: "-")
        return "\(jour):\(heure)"
    }
    /// Titres et résumés sont normalement en base64, mais pas chez tous les fournisseurs.
    private static func decode(_ v: Any?) -> String {
        guard let s = texte(v) else { return "" }
        if s.count % 4 == 0, let d = Data(base64Encoded: s), let t = String(data: d, encoding: .utf8) { return t.trimmingCharacters(in: .whitespacesAndNewlines) }
        return s
    }
}
