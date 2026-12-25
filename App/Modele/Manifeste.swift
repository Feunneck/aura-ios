import Foundation

/// Réécrit une liste HLS pour que chaque morceau repasse par l'iPhone.
enum Manifeste {
    static func recrire(_ texte: String, base: URL, vers: (URL) -> String) -> String {
        texte.components(separatedBy: .newlines).map { ligne in
            let l = ligne.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { return "" }
            guard l.hasPrefix("#") else { return URL(string: l, relativeTo: base).map { vers($0.absoluteURL) } ?? l }
            // #EXT-X-KEY, #EXT-X-MEDIA, #EXT-X-MAP… portent leur adresse dans URI="…".
            guard let d = l.range(of: "URI=\""), let f = l.range(of: "\"", range: d.upperBound..<l.endIndex),
                  let u = URL(string: String(l[d.upperBound..<f.lowerBound]), relativeTo: base), u.scheme != "data" else { return l }
            return l.replacingCharacters(in: d.upperBound..<f.lowerBound, with: vers(u.absoluteURL))
        }.joined(separator: "\n")
    }
    /// Le début reçu peut-il être celui d'une liste ? (avec ou sans marque d'ordre des octets)
    static func commence(_ d: Data) -> Bool {
        var t = d.prefix(64); if t.starts(with: [0xEF, 0xBB, 0xBF]) { t = t.dropFirst(3) }
        let u = t.drop { $0 == 10 || $0 == 13 || $0 == 32 }, m = Data("#EXTM3U".utf8)
        return u.starts(with: m.prefix(u.count))
    }
    static func estListe(type: String?, url: URL) -> Bool { type?.lowercased().contains("mpegurl") == true || url.pathExtension.lowercased() == "m3u8" }

    /// Ce que la télé voit : un numéro tiré au hasard. L'adresse d'origine, qui contient les identifiants, reste dans l'iPhone.
    static func chemin(_ jeton: String, _ numero: String, _ u: URL) -> String {
        let e = u.pathExtension.lowercased()
        return "/\(jeton)/\(numero)/flux.\(e.isEmpty || e.count > 5 ? "bin" : e)"
    }
}
/// Les seules adresses que le relais accepte d'ouvrir : le flux demandé et les morceaux cités par ses listes.
struct Guichet {
    private var adresses: [String: URL] = [:], numeros: [URL: String] = [:], usages: [String: Int] = [:], horloge = 0
    mutating func numero(_ u: URL) -> String {
        horloge += 1
        if let n = numeros[u] { usages[n] = horloge; return n }
        let n = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        adresses[n] = u; numeros[u] = n; usages[n] = horloge
        // Un direct produit des morceaux sans fin : on oublie ceux qui n'ont pas servi depuis le plus longtemps, jamais la liste en cours.
        if usages.count > 20_000 { for (v, _) in usages.sorted(by: { $0.value < $1.value }).prefix(5_000) { usages[v] = nil; if let a = adresses.removeValue(forKey: v) { numeros[a] = nil } } }
        return n
    }
    mutating func adresse(_ n: String) -> URL? {
        guard let u = adresses[n] else { return nil }
        horloge += 1; usages[n] = horloge
        return u
    }
}
/// Le relais et l'échange avec la TV ne répondent qu'aux appareils du réseau local.
enum Voisinage {
    static func admet(_ hote: String) -> Bool {
        var h = hote.lowercased().split(separator: "%").first.map(String.init) ?? ""
        if h.hasPrefix("::ffff:") { h.removeFirst(7) }
        if h == "::1" || h.hasPrefix("fe80:") || h.hasPrefix("fd") && h.contains(":") || h.hasPrefix("fc") && h.contains(":") { return true }
        let n = h.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
        guard n.count == 4, n.allSatisfy({ (0...255).contains($0) }) else { return false }
        return n[0] == 127 || n[0] == 10 || n[0] == 192 && n[1] == 168 || n[0] == 172 && (16...31).contains(n[1]) || n[0] == 169 && n[1] == 254
    }
}
