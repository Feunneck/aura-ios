import Foundation

/// Le format d'échange d'Aura TV (« aura-tv-prefs »), et ce que l'iPhone partage avec lui : favoris, liste et reprises.
enum Echange {
    enum Valeur: Hashable, Sendable {
        case texte(String), oui(Bool), entier(Int), long(Int64), decimal(Double, String), ensemble(Set<String>)
    }
    typealias Valeurs = [String: Valeur]
    /// Jamais échangés, même si l'autre appareil les envoyait.
    /// Noms exacts seulement : la TV remplace tout ce qu'elle a par ce qu'elle reçoit, une clé écartée à tort y serait perdue.
    static let exclus: Set<String> = ["host", "user", "pass", "name", "accounts"]

    static func lire(_ d: Data) -> Valeurs? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["format"] as? String == "aura-tv-prefs", let v = o["values"] as? [String: Any] else { return nil }
        var r: Valeurs = [:]
        for (k, x) in v where !exclus.contains(k) {
            guard let x = x as? [String: Any], let t = x["t"] as? String, let e = x["v"] else { continue }
            switch t {
            case "s": if let s = e as? String { r[k] = .texte(s) }
            case "b": if let b = e as? Bool { r[k] = .oui(b) }
            case "i": if let n = e as? NSNumber { r[k] = .entier(n.intValue) }
            case "l": if let n = e as? NSNumber { r[k] = .long(n.int64Value) }
            case "f", "d": if let n = e as? NSNumber { r[k] = .decimal(n.doubleValue, t) }
            case "set": if let l = e as? [Any] { r[k] = .ensemble(Set(l.map { "\($0)" })) }
            default: break
            }
        }
        return r
    }
    static func ecrire(_ v: Valeurs, date: Date = .now) -> Data {
        let l = v.filter { !exclus.contains($0.key) }.mapValues { x -> [String: Any] in
            switch x {
            case .texte(let s): ["t": "s", "v": s]
            case .oui(let b): ["t": "b", "v": b]
            case .entier(let n): ["t": "i", "v": n]
            case .long(let n): ["t": "l", "v": n]
            case .decimal(let d, let t): ["t": t, "v": d]
            case .ensemble(let s): ["t": "set", "v": s.sorted()]
            }
        }
        return (try? JSONSerialization.data(withJSONObject: ["format": "aura-tv-prefs", "version": 1, "date": Int64(date.timeIntervalSince1970 * 1000), "values": l] as [String: Any])) ?? Data()
    }

    /// Une entrée de « Reprendre » d'Aura TV ; `suivant` : épisode pas encore commencé.
    struct Entree: Hashable, Sendable { var cle: String; var position: Double; var duree: Double; var date: Date; var titre = ""; var image = ""; var detail = ""; var suivant = false }
    static func reprises(_ v: Valeurs) -> [Entree] {
        guard case .texte(let s)? = v["continue"], let o = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] else { return [] }
        return o.compactMap { k, x in
            guard let x = x as? [String: Any], let p = x["p"] as? NSNumber else { return nil }
            func n(_ c: String) -> Double { (x[c] as? NSNumber)?.doubleValue ?? 0 }
            return Entree(cle: k, position: p.doubleValue / 1000, duree: n("d") / 1000, date: Date(timeIntervalSince1970: n("t") / 1000), titre: x["n"] as? String ?? "", image: x["i"] as? String ?? "", detail: x["s"] as? String ?? "", suivant: x["x"] as? Bool ?? false)
        }.filter { (0...360_000).contains($0.position) && (0...360_000).contains($0.duree) }.sorted { $0.date > $1.date }
    }
    static func texte(_ l: [Entree]) -> String {
        // Comme Aura TV : une seule reprise par série, quarante au plus.
        var vus = Set<String>(), o: [String: Any] = [:]
        for e in l.sorted(by: { $0.date > $1.date }) {
            let k = e.cle.hasPrefix("ep:") ? e.cle.split(separator: ":").prefix(2).joined(separator: ":") : e.cle
            guard o.count < 40, vus.insert(k).inserted else { continue }
            o[e.cle] = ["p": Int64(e.position * 1000), "d": Int64(e.duree * 1000), "t": Int64(e.date.timeIntervalSince1970 * 1000), "n": e.titre, "i": e.image, "s": e.detail, "x": e.suivant] as [String: Any]
        }
        return (try? JSONSerialization.data(withJSONObject: o)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
    static func ensemble(_ v: Valeurs, _ k: String) -> Set<String> { if case .ensemble(let s)? = v[k] { s } else { [] } }

    /// Fusion à trois : ce qui a été retiré d'un côté depuis le dernier échange l'est aussi de l'autre.
    static func fusionner(ici: Set<String>, la: Set<String>, avant: Set<String>?) -> Set<String> {
        guard let avant else { return ici.union(la) }
        return ici.union(la).subtracting(avant.subtracting(ici)).subtracting(avant.subtracting(la))
    }
    /// Réponse à « GET /prefs?code=1234 » : 200, 403 (mauvais code) ou 404.
    static func reponse(_ ligne: String, code: String) -> Int {
        guard let r = ligne.range(of: #"^GET /prefs\?code=\d{4}(?!\d)"#, options: .regularExpression) else { return 404 }
        return ligne[r].hasSuffix(code) ? 200 : 403
    }
}
