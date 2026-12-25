import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Fiches enrichies de TMDB, avec la clé personnelle saisie dans les réglages. Sans clé, l'appli s'en passe.
/// Aura utilise l'API TMDB sans être approuvée ni certifiée par TMDB.
struct Tmdb: Sendable {
    struct Personne: Hashable, Sendable, Identifiable { let id: Int; let nom: String; let role: String; let photo: String? }
    struct Fiche: Sendable { var logo: String?; var fond: String?; var resume = ""; var note: Double?; var age: String?; var etat: String?; var distribution: [Personne] = []; var saga: Int?; var nomSaga: String?; var proches: [Ref] = [] }
    struct Ref: Hashable, Sendable { let serie: Bool; let id: Int }
    let cle: String

    private static func image(_ v: Any?, _ taille: String) -> String? { (v as? String).flatMap { $0.hasPrefix("/") ? "https://image.tmdb.org/t/p/\(taille)\($0)" : nil } }
    private static func refs(_ v: Any?, _ type: String? = nil) -> [Ref] {
        var vus = Set<Ref>()
        return (v as? [[String: Any]] ?? []).compactMap { d in
            guard let id = d["id"] as? Int, let t = type ?? d["media_type"] as? String, t == "movie" || t == "tv" else { return nil }
            let r = Ref(serie: t == "tv", id: id)
            return vus.insert(r).inserted ? r : nil
        }
    }
    static func fiche(_ json: Any, serie: Bool = false) -> Fiche {
        let o = json as? [String: Any] ?? [:]
        var f = Fiche()
        let logos = (o["images"] as? [String: Any])?["logos"] as? [[String: Any]] ?? []
        for langue in ["fr", "en"] where f.logo == nil {
            f.logo = image(logos.filter { $0["iso_639_1"] as? String == langue }.max { ($0["vote_average"] as? Double ?? 0) < ($1["vote_average"] as? Double ?? 0) }?["file_path"], "w500")
        }
        if f.logo?.hasSuffix(".svg") == true { f.logo = nil }
        f.fond = image(o["backdrop_path"], "w1280"); f.resume = o["overview"] as? String ?? ""
        if (o["vote_count"] as? Int ?? 0) >= 20 { f.note = o["vote_average"] as? Double }
        f.etat = ["Returning Series": "En cours", "In Production": "En cours", "Ended": "Terminée", "Canceled": "Annulée"][o["status"] as? String ?? ""]
        let gens = (o["aggregate_credits"] as? [String: Any] ?? o["credits"] as? [String: Any])?["cast"] as? [[String: Any]] ?? []
        f.distribution = gens.prefix(15).compactMap { p in
            guard let id = p["id"] as? Int, let n = p["name"] as? String else { return nil }
            let role = p["character"] as? String ?? (p["roles"] as? [[String: Any]])?.first?["character"] as? String ?? ""
            return Personne(id: id, nom: n, role: role, photo: image(p["profile_path"], "w185"))
        }
        let s = o["belongs_to_collection"] as? [String: Any]
        f.saga = s?["id"] as? Int; f.nomSaga = s?["name"] as? String
        f.proches = refs((o["recommendations"] as? [String: Any])?["results"], serie ? "tv" : "movie")
        func france(_ k: String) -> [String: Any]? { ((o[k] as? [String: Any])?["results"] as? [[String: Any]])?.first { $0["iso_3166_1"] as? String == "FR" } }
        let brut = france("content_ratings")?["rating"] as? String ?? (france("release_dates")?["release_dates"] as? [[String: Any]])?.lazy.compactMap { $0["certification"] as? String }.first { !$0.isEmpty }
        if let n = brut.flatMap({ Int($0.filter(\.isNumber)) }), (10...18).contains(n) { f.age = "\(n)+" }
        return f
    }

    private static let session: URLSession = { let c = URLSessionConfiguration.ephemeral; c.requestCachePolicy = .returnCacheDataElseLoad; c.timeoutIntervalForRequest = 12; return URLSession(configuration: c) }()
    private func lire(_ chemin: String, _ plus: String = "", frais: Bool = false) async -> Any? {
        guard let u = URL(string: "https://api.themoviedb.org/3/\(chemin)?api_key=\(cle)&language=fr-FR\(plus)") else { return nil }
        var r = URLRequest(url: u)
        if frais { r.cachePolicy = .useProtocolCachePolicy }
        guard let (d, h) = try? await Self.session.data(for: r), (h as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }
    func fiche(_ r: Ref) async -> Fiche? {
        await lire("\(r.serie ? "tv" : "movie")/\(r.id)", "&append_to_response=images,recommendations,\(r.serie ? "aggregate_credits,content_ratings" : "credits,release_dates")&include_image_language=fr,en,null").map { Self.fiche($0, serie: r.serie) }
    }
    func tendances() async -> [Ref] {
        var l: [Ref] = []
        for p in 1...3 { l += Self.refs((await lire("trending/all/week", "&page=\(p)", frais: true) as? [String: Any])?["results"]) }
        return l
    }
    func saga(_ id: Int) async -> [Ref] {
        let l = (await lire("collection/\(id)") as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        return Self.refs(l.sorted { ($0["release_date"] as? String ?? "9") < ($1["release_date"] as? String ?? "9") }, "movie")
    }
    /// Acteurs et réalisateurs dont le nom correspond.
    func personnes(_ nom: String) async -> [Personne] {
        guard let q = nom.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return [] }
        return Self.personnes(await lire("search/person", "&include_adult=false&query=\(q)") as Any)
    }
    static func personnes(_ json: Any) -> [Personne] {
        ((json as? [String: Any])?["results"] as? [[String: Any]] ?? []).prefix(12).compactMap { p in
            guard let id = p["id"] as? Int, let n = p["name"] as? String, let photo = image(p["profile_path"], "w185") else { return nil }
            let connu = (p["known_for"] as? [[String: Any]])?.first
            return Personne(id: id, nom: n, role: connu?["title"] as? String ?? connu?["name"] as? String ?? "", photo: photo)
        }
    }
    func filmographie(_ id: Int) async -> [Ref] {
        let c = (await lire("person/\(id)", "&append_to_response=combined_credits") as? [String: Any])?["combined_credits"] as? [String: Any]
        let l = (c?["cast"] as? [[String: Any]] ?? []) + (c?["crew"] as? [[String: Any]] ?? [])
        return Self.refs(l.sorted { ($0["popularity"] as? Double ?? 0) > ($1["popularity"] as? Double ?? 0) })
    }
    /// nil : la clé marche.
    func essayer() async -> String? {
        guard let u = URL(string: "https://api.themoviedb.org/3/configuration?api_key=\(cle)"), let (_, r) = try? await URLSession(configuration: .ephemeral).data(from: u) else { return "TMDB est injoignable." }
        let c = (r as? HTTPURLResponse)?.statusCode ?? 0
        return c == 200 ? nil : c == 401 ? "Clé refusée. Il faut la « clé d'API » de 32 caractères." : "TMDB répond \(c)."
    }
}
