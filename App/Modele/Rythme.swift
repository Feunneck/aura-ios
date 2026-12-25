import Foundation

/// Apprend jusqu'où on peut aller vite avec ce fournisseur, et revient à la prudence dès que ça casse.
struct Rythme {
    static let prudent = 0.4, vif = 0.12
    private let reglages: UserDefaults
    private var dernierZap = -10.0, suite = -10.0, rates = 0, soupcon = false
    init(_ r: UserDefaults = .standard) { reglages = r }

    /// Deux ouvertures rapides ratées, puis réussies plus lentement : ce serveur a besoin de souffler entre deux chaînes. On réessaie d'aller vite une semaine plus tard.
    private var lent: Bool { Date.now.timeIntervalSince1970 - reglages.double(forKey: "serveurLent") < 7 * 86400 }
    mutating func zap(_ t: Double) { suite = dernierZap; dernierZap = t; soupcon = false }
    /// Délai entre la fermeture d'une chaîne et l'ouverture de la suivante. Quand on zappe en rafale, seule la dernière doit s'ouvrir.
    func delai(_ t: Double) -> Double { lent || dernierZap - suite < 1.2 && t - dernierZap < 1 ? Self.prudent : Self.vif }
    mutating func soupconner() { soupcon = true }
    mutating func innocenter() { soupcon = false }
    /// Ratée en allant vite, puis réussie sans se presser : c'était bien la vitesse, pas la chaîne.
    mutating func reussite() {
        guard soupcon else { rates = 0; return }
        soupcon = false; rates += 1
        if rates >= 2 { rates = 0; reglages.set(Date.now.timeIntervalSince1970, forKey: "serveurLent") }
    }

    /// Deux chaînes 4K refusées par le lecteur d'Apple et aucune acceptée : les autres commencent par VLC.
    /// Réexaminé chaque semaine : une erreur ne doit pas priver pour toujours d'AirPlay et de l'image dans l'image.
    var quatreKVLC: Bool { Date.now.timeIntervalSince1970 - reglages.double(forKey: "4KDate") < 7 * 86400 && !reglages.bool(forKey: "4KApple") && (reglages.array(forKey: "4KVLC")?.count ?? 0) >= 2 }
    func noter4K(_ chaine: Int, apple: Bool) {
        if apple { reglages.set(true, forKey: "4KApple"); return }
        if Date.now.timeIntervalSince1970 - reglages.double(forKey: "4KDate") > 7 * 86400 { reglages.removeObject(forKey: "4KVLC"); reglages.set(Date.now.timeIntervalSince1970, forKey: "4KDate") }
        let l = reglages.array(forKey: "4KVLC") as? [Int] ?? []
        if !l.contains(chaine) { reglages.set(Array((l + [chaine]).suffix(5)), forKey: "4KVLC") }
    }
}

/// Temps de lancement, pour vérifier les gains sur le vrai téléphone.
@MainActor enum Chrono {
    static var debut = ProcessInfo.processInfo.systemUptime
    static var ouvert: Double?, complet: Double?
    static var depuisLancement: Double { ProcessInfo.processInfo.systemUptime - debut }
}
