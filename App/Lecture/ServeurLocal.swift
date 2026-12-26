import Foundation
import Network

/// Petit serveur de fichiers : la boucle interne pour le direct en pause, le réseau local pour l'échange avec Aura TV.
final class ServeurLocal: @unchecked Sendable {
    struct Reponse { var code = 200; var type = "application/octet-stream"; var corps = Data(); var fichier: URL?; var entetes: [String: String] = [:] }
    private let file = DispatchQueue(label: "io.aura.lecteur.serveur")
    private var ecoute: NWListener?
    private var liens: [ObjectIdentifier: NWConnection] = [:]
    /// Reçoit la première ligne de la demande (« GET /x HTTP/1.1 »), sur la file du serveur.
    private let repondre: @Sendable (String) -> Reponse
    init(_ repondre: @escaping @Sendable (String) -> Reponse) { self.repondre = repondre }

    /// `annonce` : nom et type Bonjour ; sans elle, seul l'iPhone lui-même peut se connecter.
    func demarrer(port: UInt16 = 0, annonce: (nom: String, type: String)? = nil) async -> UInt16? {
        await withCheckedContinuation { suite in
            file.async {
                let p = NWParameters.tcp
                p.allowLocalEndpointReuse = true
                if annonce == nil { p.requiredInterfaceType = .loopback } else { p.prohibitedInterfaceTypes = [.cellular] }
                let essai = NWEndpoint.Port(rawValue: port) ?? .any
                guard let e = (try? NWListener(using: p, on: essai)) ?? (try? NWListener(using: p)) else { suite.resume(returning: nil); return }
                self.ecoute = e
                if let a = annonce { e.service = NWListener.Service(name: a.nom, type: a.type) }
                var rendu = false
                func finir(_ v: UInt16?) { if !rendu { rendu = true; suite.resume(returning: v) } }
                e.stateUpdateHandler = { s in
                    switch s { case .ready: finir(e.port?.rawValue); case .failed, .cancelled: finir(nil); default: break }
                }
                e.newConnectionHandler = { [weak self] c in self?.accueillir(c) }
                self.file.asyncAfter(deadline: .now() + 4) { finir(nil) }
                e.start(queue: self.file)
            }
        }
    }
    func arreter() {
        file.async {
            self.ecoute?.cancel(); self.ecoute = nil
            for c in self.liens.values { c.cancel() }
            self.liens = [:]
        }
    }
    private func accueillir(_ c: NWConnection) {
        // En IPv6, la TV peut se présenter avec une adresse publique : le code à 4 chiffres fait alors barrage.
        guard c.voisin || c.ipv6 else { c.cancel(); return }
        let k = ObjectIdentifier(c)
        liens[k] = c
        c.stateUpdateHandler = { [weak self] s in switch s { case .failed, .cancelled: self?.liens[k] = nil; default: break } }
        c.start(queue: file); lire(c, Data())
    }
    private func lire(_ c: NWConnection, _ deja: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] d, _, fini, erreur in
            guard let self else { c.cancel(); return }
            let tout = deja + (d ?? Data())
            if let r = tout.range(of: Data("\r\n\r\n".utf8)) { self.traiter(c, String(decoding: tout[..<r.lowerBound], as: UTF8.self)) }
            else if fini || erreur != nil || tout.count > 32_768 { c.cancel() }
            else { self.lire(c, tout) }
        }
    }
    private static let mots = [200: "OK", 206: "Partial Content", 403: "Forbidden", 404: "Not Found", 416: "Range Not Satisfiable"]
    private func traiter(_ c: NWConnection, _ demande: String) {
        let lignes = demande.components(separatedBy: "\r\n")
        var r = repondre(lignes.first ?? "")
        if let f = r.fichier { if let d = try? Data(contentsOf: f, options: .mappedIfSafe) { r.corps = d } else { r = Reponse(code: 404) } }
        var plus = ""
        let total = r.corps.count
        if r.code == 200, let l = lignes.first(where: { $0.lowercased().hasPrefix("range:") }), let b = Self.bornes(l, total) {
            r.corps = r.corps[r.corps.startIndex + b.lowerBound ..< r.corps.startIndex + b.upperBound]
            r.code = 206; plus = "Content-Range: bytes \(b.lowerBound)-\(b.upperBound - 1)/\(total)\r\n"
        }
        for (k, v) in r.entetes { plus += "\(k): \(v)\r\n" }
        let tete = "HTTP/1.1 \(r.code) \(Self.mots[r.code] ?? "Status")\r\nContent-Type: \(r.type)\r\nContent-Length: \(r.corps.count)\r\nAccept-Ranges: bytes\r\nCache-Control: no-store\r\n\(plus)Connection: close\r\n\r\n"
        let corps = lignes.first?.hasPrefix("HEAD") == true ? Data() : r.corps
        c.send(content: Data(tete.utf8) + corps, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }
    static func bornes(_ ligne: String, _ total: Int) -> Range<Int>? {
        guard let e = ligne.range(of: "bytes="), total > 0 else { return nil }
        let p = ligne[e.upperBound...].split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard p.count == 2 else { return nil }
        if let a = p[0] { let b = min(p[1] ?? total - 1, total - 1); return a <= b ? a..<(b + 1) : nil }
        return p[1].flatMap { $0 > 0 ? max(0, total - $0)..<total : nil }
    }
}
