import Foundation

/// Pendant une pause du direct, garde la suite sur l'iPhone et la redonne au lecteur comme une liste HLS locale.
final class Enregistreur: @unchecked Sendable {
    private let source: URL
    private let dossier = URL.temporaryDirectory.appending(path: "direct-" + UUID().uuidString)
    private let session: URLSession
    private let verrou = NSLock()
    private var morceaux: [Differe.Morceau] = []
    private var cible = 6.0, termine = false, octets = 0
    private var tache: Task<Void, Never>?
    private var serveur: ServeurLocal?
    private let jeton = UUID().uuidString
    /// Ce que la première liste contenait déjà : le direct du moment où la pause a commencé est à cette distance du début.
    private var avance: Double?
    private static let dureeMax = 5400.0, octetsMax = 4_000_000_000

    init(_ u: URL, configuration c: URLSessionConfiguration = .ephemeral) {
        source = u
        c.timeoutIntervalForRequest = 12; c.httpMaximumConnectionsPerHost = 1
        session = URLSession(configuration: c)
    }
    deinit { arreter() }
    /// Des restes d'une session précédente, si l'appli a été fermée pendant une pause.
    static func nettoyer() {
        let l = (try? FileManager.default.contentsOfDirectory(at: URL.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        for u in l where u.lastPathComponent.hasPrefix("direct-") { try? FileManager.default.removeItem(at: u) }
    }

    private func lire<T>(_ f: () -> T) -> T { verrou.lock(); defer { verrou.unlock() }; return f() }
    var duree: Double { lire { morceaux.reduce(0) { $0 + $1.duree } } }
    var pret: Bool { lire { !morceaux.isEmpty } }
    var arrete: Bool { lire { termine } }
    var debutDirect: Double? { lire { avance } }

    func demarrer() {
        guard tache == nil else { return }
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        tache = Task.detached(priority: .userInitiated) { [weak self] in await self?.boucle() }
    }
    func arreter() {
        tache?.cancel(); tache = nil
        serveur?.arreter(); serveur = nil
        session.invalidateAndCancel()
        try? FileManager.default.removeItem(at: dossier)
    }
    /// L'adresse à donner au lecteur.
    func adresse() async -> URL? {
        let j = jeton, d = dossier
        let s = ServeurLocal { [weak self] ligne in
            guard let self, let c = ligne.split(separator: " ").dropFirst().first.map(String.init), c.hasPrefix("/\(j)/") else { return .init(code: 404) }
            let nom = String(c.dropFirst(j.count + 2))
            if nom == "direct.m3u8" { return .init(type: "application/vnd.apple.mpegurl", corps: Data(self.liste().utf8)) }
            guard nom.range(of: #"^\d+\.ts$"#, options: .regularExpression) != nil else { return .init(code: 404) }
            return .init(type: "video/mp2t", fichier: d.appending(path: nom))
        }
        serveur?.arreter(); serveur = s
        guard let p = await s.demarrer() else { return nil }
        return URL(string: "http://127.0.0.1:\(p)/\(j)/direct.m3u8")
    }
    private func liste() -> String { lire { Differe.ecrire(morceaux, cible: cible, finie: termine) } }

    private func charger(_ u: URL) async -> (Data, URL)? {
        guard let (d, r) = try? await session.data(from: u), (r as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else { return nil }
        return (d, r.url ?? u)
    }
    private func boucle() async {
        var url = source, dernier = -1, rates = 0
        let depart = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            var attente = 2.0
            if let (d, base) = await charger(url) {
                switch Differe.lire(String(decoding: d, as: UTF8.self), base: base) {
                case .maitre(let u): url = u; continue
                case .impossible: finir(); return
                case .liste(let l):
                    rates = 0; attente = max(1, l.cible / 2)
                    // Un numéro qui repart en arrière : le fournisseur a relancé la chaîne.
                    let relance = (l.morceaux.last?.numero ?? 0) < dernier - 5
                    if relance { dernier = -1 }
                    if lire({ avance }) == nil { verrou.lock(); avance = l.finie ? 0 : l.morceaux.reduce(0) { $0 + $1.duree }; cible = l.cible; verrou.unlock() }
                    for (i, var m) in l.morceaux.enumerated() where m.numero > dernier {
                        // Une liste complète (rediffusion) ne se télécharge pas d'un coup.
                        if l.finie, duree > ProcessInfo.processInfo.systemUptime - depart + 60 { break }
                        guard !Task.isCancelled, let (t, _) = await charger(m.url) else { attente = 1; break }
                        if (relance && i == 0) || (dernier >= 0 && m.numero > dernier + 1) { m.coupure = true }
                        guard let place = garder(t, m) else { finir(); return }
                        dernier = m.numero
                        if !place { finir(); return }
                    }
                    if l.finie, dernier == l.morceaux.last?.numero { finir(); return }
                }
            } else { rates += 1; if rates > 20 { finir(); return } }
            try? await Task.sleep(for: .seconds(attente))
        }
    }
    /// nil : écriture impossible ; false : limite atteinte.
    private func garder(_ d: Data, _ m: Differe.Morceau) -> Bool? {
        let n = lire { morceaux.count }
        guard (try? d.write(to: dossier.appending(path: "\(n).ts"))) != nil else { return nil }
        let libre = (try? dossier.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        verrou.lock(); defer { verrou.unlock() }
        morceaux.append(m); octets += d.count
        return morceaux.reduce(0) { $0 + $1.duree } < Self.dureeMax && octets < Self.octetsMax && libre > 800_000_000
    }
    private func finir() { verrou.lock(); termine = true; verrou.unlock() }
}
