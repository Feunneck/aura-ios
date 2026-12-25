import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Génériques, résumés et fins d'épisode : la base publique TheIntroDB, la même que celle d'Aura TV.
struct Passage: Codable, Hashable, Sendable {
    enum Genre: String, Codable, Sendable { case resume, generique, fin
        var texte: String { switch self { case .resume: "Passer le résumé"; case .generique: "Passer le générique"; case .fin: "Épisode suivant" } }
    }
    let genre: Genre
    let debut: Double
    /// nil : jusqu'à la fin.
    let fin: Double?

    static func lire(_ json: Any) -> [Passage] {
        let o = json as? [String: Any] ?? [:]
        func l(_ k: String, _ g: Genre) -> [Passage] {
            (o[k] as? [[String: Any]] ?? []).compactMap { x in
                let a = Lecture.entier(x["start_ms"]).map { Double($0) / 1000 }, b = Lecture.entier(x["end_ms"]).map { Double($0) / 1000 }
                if g == .fin { return a.map { Passage(genre: g, debut: $0, fin: b) } }
                guard let b, b - (a ?? 0) >= 5 else { return nil }
                return Passage(genre: g, debut: a ?? 0, fin: b)
            }
        }
        return (l("recap", .resume) + l("intro", .generique) + l("credits", .fin)).sorted { $0.debut < $1.debut }
    }
    static func adresse(tmdb: Int, saison: Int, episode: Int, duree: Double) -> URL {
        URL(string: "https://api.theintrodb.org/v4/media?tmdb_id=\(tmdb)&season=\(saison)&episode=\(episode)" + (duree >= 300 ? "&duration_ms=\(Int(duree * 1000))" : ""))!
    }
    private static let session: URLSession = { let c = URLSessionConfiguration.default; c.requestCachePolicy = .returnCacheDataElseLoad; c.timeoutIntervalForRequest = 10; return URLSession(configuration: c) }()
    static func chercher(tmdb: Int, saison: Int, episode: Int, duree: Double) async -> [Passage] {
        guard tmdb > 0, saison > 0, let (d, r) = try? await session.data(from: adresse(tmdb: tmdb, saison: saison, episode: episode, duree: duree)), (r as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: d) else { return [] }
        return lire(j)
    }
    /// Le passage à proposer maintenant ; pas dans les deux dernières secondes, où sauter n'apporte rien.
    static func a(_ t: Double, _ l: [Passage], duree: Double) -> Passage? {
        l.first { $0.genre == .fin ? t >= $0.debut && duree - $0.debut < 900 && t < ($0.fin ?? duree) : t >= $0.debut && t < ($0.fin ?? 0) - 2 }
    }
}
