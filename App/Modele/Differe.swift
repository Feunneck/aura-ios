import Foundation

/// Listes HLS du direct mis en pause : ce qu'on lit chez le fournisseur, ce qu'on redonne au lecteur.
enum Differe {
    struct Morceau: Hashable, Sendable {
        let numero: Int
        let url: URL
        let duree: Double
        var coupure = false
        /// Lignes à recopier devant le morceau (clé, carte), adresses complètes.
        var entetes: [String] = []
    }
    struct Liste: Sendable { var morceaux: [Morceau] = []; var cible = 6.0; var finie = false }
    enum Lue: Sendable { case liste(Liste), maitre(URL), impossible }

    static func lire(_ texte: String, base: URL) -> Lue {
        let l = texte.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard l.first?.hasPrefix("#EXTM3U") == true else { return .impossible }
        if l.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) {
            var mieux: (Int, URL)?
            for (i, x) in l.enumerated() where x.hasPrefix("#EXT-X-STREAM-INF") {
                guard i + 1 < l.count, let u = URL(string: l[i + 1], relativeTo: base)?.absoluteURL else { continue }
                // Un son principal livré à part serait perdu : mieux vaut renoncer.
                if let g = attribut("AUDIO", x), l.contains(where: { $0.hasPrefix("#EXT-X-MEDIA") && attribut("GROUP-ID", $0) == g && attribut("DEFAULT", $0) == "YES" && attribut("URI", $0) != nil }) { continue }
                let d = Int(attribut("BANDWIDTH", x) ?? "") ?? 0
                if mieux == nil || d > mieux!.0 { mieux = (d, u) }
            }
            return mieux.map { .maitre($0.1) } ?? .impossible
        }
        var r = Liste(), numero = 0, duree: Double?, coupure = false, cle: String?, carte: String?
        for x in l {
            if x.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") { numero = Int(x.dropFirst(22)) ?? 0 }
            else if x.hasPrefix("#EXT-X-TARGETDURATION:") { r.cible = Double(x.dropFirst(22)) ?? 6 }
            else if x.hasPrefix("#EXTINF:") { duree = Double(x.dropFirst(8).prefix { $0 != "," }) }
            else if x == "#EXT-X-DISCONTINUITY" { coupure = true }
            else if x == "#EXT-X-ENDLIST" { r.finie = true }
            else if x.hasPrefix("#EXT-X-BYTERANGE") { return .impossible }
            else if x.hasPrefix("#EXT-X-KEY:") { cle = attribut("METHOD", x) == "NONE" ? nil : absolu(x, base) }
            else if x.hasPrefix("#EXT-X-MAP:") { carte = absolu(x, base) }
            else if !x.hasPrefix("#") {
                if let d = duree, let u = URL(string: x, relativeTo: base)?.absoluteURL {
                    var e = carte.map { [$0] } ?? []
                    // Sans vecteur explicite, il dépend du numéro d'origine, que la copie ne garde pas.
                    if let c = cle { e.append(attribut("IV", c) == nil ? c + String(format: ",IV=0x%032x", numero) : c) }
                    r.morceaux.append(Morceau(numero: numero, url: u, duree: d, coupure: coupure, entetes: e))
                }
                numero += 1; duree = nil; coupure = false
            }
        }
        return .liste(r)
    }
    static func ecrire(_ l: [Morceau], cible: Double, finie: Bool) -> String {
        var t = "#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-TARGETDURATION:\(Int(max(cible, l.map(\.duree).max() ?? 0).rounded(.up)))\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:EVENT\n"
        var avant: [String] = []
        for (i, m) in l.enumerated() {
            if m.coupure, i > 0 { t += "#EXT-X-DISCONTINUITY\n" }
            if m.entetes != avant {
                if m.entetes.allSatisfy({ !$0.hasPrefix("#EXT-X-KEY") }), avant.contains(where: { $0.hasPrefix("#EXT-X-KEY") }) { t += "#EXT-X-KEY:METHOD=NONE\n" }
                t += m.entetes.map { $0 + "\n" }.joined(); avant = m.entetes
            }
            t += String(format: "#EXTINF:%.3f,\n", m.duree) + "\(i).ts\n"
        }
        return finie ? t + "#EXT-X-ENDLIST\n" : t
    }
    private static func attribut(_ n: String, _ l: String) -> String? {
        guard let r = l.range(of: "(^|[:,])\(n)=(\"[^\"]*\"|[^,]*)", options: .regularExpression) else { return nil }
        return String(l[r].drop { $0 != "=" }.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
    private static func absolu(_ l: String, _ base: URL) -> String {
        guard let u = attribut("URI", l), let a = URL(string: u, relativeTo: base) else { return l }
        return l.replacingOccurrences(of: "URI=\"\(u)\"", with: "URI=\"\(a.absoluteString)\"")
    }
}
