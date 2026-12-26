import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Des sous-titres posés par Aura sur l'image, avec les deux lecteurs.
struct Replique: Hashable, Sendable { let debut: Double; let fin: Double; let texte: String }

enum Srt {
    static func lire(_ d: Data) -> [Replique] {
        var t = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? String(decoding: d, as: UTF8.self)
        t = t.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var r: [Replique] = [], heure: (Double, Double)?, lignes: [String] = []
        func finir() {
            // Le numéro de la réplique suivante, collé sans ligne vide, n'est pas du texte.
            let x = lignes.map(nettoyer).filter { !$0.isEmpty }.joined(separator: "\n")
            if let h = heure, !x.isEmpty, h.1 > h.0 { r.append(Replique(debut: h.0, fin: h.1, texte: x)) }
            heure = nil; lignes = []
        }
        for l in t.components(separatedBy: "\n") {
            if let f = l.range(of: "-->"), let a = secondes(l[..<f.lowerBound]), let b = secondes(l[f.upperBound...]) {
                if let n = lignes.last, Int(n.trimmingCharacters(in: .whitespaces)) != nil { lignes.removeLast() }
                finir(); heure = (a, b)
            } else if l.trimmingCharacters(in: .whitespaces).isEmpty { finir() } else { lignes.append(l) }
        }
        finir()
        return r.sorted { $0.debut < $1.debut }
    }
    /// « 00:01:02,500 » ou « 01:02.500 ».
    private static func secondes(_ s: Substring) -> Double? {
        let mot = s.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? ""
        let p = mot.replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        guard (2...3).contains(p.count), !p.contains(where: { $0 == nil }) else { return nil }
        return p.reduce(0) { $0 * 60 + $1! }
    }
    private static func nettoyer(_ l: String) -> String {
        l.replacingOccurrences(of: #"<[^>]*>|\{\\[^}]*\}"#, with: "", options: .regularExpression).replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespaces)
    }
    /// Le format que la télé comprend.
    static func vtt(_ l: [Replique], decalage: Double) -> String {
        func h(_ t: Double) -> String { let m = Int((max(0, t) * 1000).rounded()); return String(format: "%02d:%02d:%02d.%03d", m / 3_600_000, m / 60_000 % 60, m / 1000 % 60, m % 1000) }
        return "WEBVTT\nX-TIMESTAMP-MAP=LOCAL:00:00:00.000,MPEGTS:0\n\n" + l.filter { $0.fin + decalage > 0 }.map { "\(h($0.debut + decalage)) --> \(h($0.fin + decalage))\n\($0.texte)\n\n" }.joined()
    }
    /// Ce qui se dit à cet instant ; la liste est triée, la recherche est immédiate même dix fois par seconde.
    static func a(_ t: Double, _ l: [Replique]) -> String? {
        var bas = 0, haut = l.count
        while bas < haut { let m = (bas + haut) / 2; if l[m].debut <= t { bas = m + 1 } else { haut = m } }
        let x = l[max(0, bas - 3)..<bas].filter { $0.fin > t }.map(\.texte)
        return x.isEmpty ? nil : x.joined(separator: "\n")
    }
}

/// OpenSubtitles, avec la clé personnelle saisie dans les réglages.
struct SousTitres: Sendable {
    struct Choix: Identifiable, Hashable, Sendable { let id: Int; let nom: String; let langue: String; let telechargements: Int; let sourds: Bool; let traduitParMachine: Bool }
    enum Erreur: LocalizedError { case cle, quota(String?), panne(Int), reseau
        var errorDescription: String? { switch self { case .cle: "OpenSubtitles refuse cette clé."; case .quota(let r): "Nombre de téléchargements du jour atteint." + (r.map { " Retour dans \($0)." } ?? ""); case .panne(let c): "OpenSubtitles répond \(c)."; case .reseau: "OpenSubtitles est injoignable." } }
    }
    let cle: String
    private static let base = "https://api.opensubtitles.com/api/v1/"

    static func adresse(titre: String, annee: Int?, tmdb: Int, episode: (Int, Int)?, langue: String) -> URL {
        // Le service redirige les demandes dont les paramètres ne sont pas dans l'ordre alphabétique et en minuscules.
        var q: [(String, String)] = [("languages", langue), ("order_by", "download_count")]
        if tmdb > 0 { q.append((episode == nil ? "tmdb_id" : "parent_tmdb_id", "\(tmdb)")) } else { q.append(("query", titre.lowercased())); if episode == nil, let annee { q.append(("year", "\(annee)")) } }
        if let e = episode { q += [("episode_number", "\(e.1)"), ("season_number", "\(e.0)")] }
        var c = URLComponents(string: base + "subtitles")!
        c.queryItems = q.sorted { $0.0 < $1.0 }.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c.url!
    }
    static func choix(_ json: Any) -> [Choix] {
        ((json as? [String: Any])?["data"] as? [[String: Any]] ?? []).compactMap { x in
            guard let a = x["attributes"] as? [String: Any], let f = (a["files"] as? [[String: Any]])?.first, let id = Lecture.entier(f["file_id"]) else { return nil }
            return Choix(id: id, nom: Lecture.texte(a["release"]) ?? Lecture.texte(f["file_name"]) ?? "Sous-titres", langue: Lecture.texte(a["language"]) ?? "", telechargements: Lecture.entier(a["download_count"]) ?? 0,
                         sourds: a["hearing_impaired"] as? Bool ?? false, traduitParMachine: (a["ai_translated"] as? Bool ?? false) || (a["machine_translated"] as? Bool ?? false))
        }.enumerated().sorted { ($0.element.traduitParMachine ? 1 : 0, $0.offset) < ($1.element.traduitParMachine ? 1 : 0, $1.offset) }.map(\.element)
    }
    /// Rien sur le disque : la clé voyage avec chaque demande.
    private static let session = URLSession(configuration: .ephemeral)
    private func demander(_ u: URL, corps: [String: Any]? = nil) async throws -> Any {
        var r = URLRequest(url: u); r.timeoutInterval = 15
        r.setValue(cle, forHTTPHeaderField: "Api-Key"); r.setValue("Aura v0.5", forHTTPHeaderField: "User-Agent"); r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let corps { r.httpMethod = "POST"; r.httpBody = try? JSONSerialization.data(withJSONObject: corps); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        guard let (d, h) = try? await Self.session.data(for: r) else { throw Erreur.reseau }
        let code = (h as? HTTPURLResponse)?.statusCode ?? 0, json = try? JSONSerialization.jsonObject(with: d)
        switch code {
        case 200..<300: return json ?? [:]
        case 401, 403: throw Erreur.cle
        case 406, 429: throw Erreur.quota(Lecture.texte((json as? [String: Any])?["reset_time"]))
        default: throw Erreur.panne(code)
        }
    }
    func chercher(titre: String, annee: Int?, tmdb: Int, episode: (Int, Int)?, langue: String = "fr") async throws -> [Choix] {
        Self.choix(try await demander(Self.adresse(titre: titre, annee: annee, tmdb: tmdb, episode: episode, langue: langue)))
    }
    func telecharger(_ c: Choix) async throws -> Data {
        let j = try await demander(URL(string: Self.base + "download")!, corps: ["file_id": c.id, "sub_format": "srt"])
        guard let l = Lecture.texte((j as? [String: Any])?["link"]), let u = URL(string: l) else { throw Erreur.reseau }
        guard let (d, _) = try? await Self.session.data(from: u) else { throw Erreur.reseau }
        return d
    }
}
