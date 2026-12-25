import Foundation
import Network
import Observation
import UIKit

/// Échange des favoris, de la liste et des reprises avec Aura TV sur le même Wi-Fi, avec son code à 4 chiffres.
@MainActor @Observable
final class EchangeReseau {
    struct Appareil: Identifiable, Hashable { let nom: String; let endroit: NWEndpoint; var id: String { nom } }
    enum Etape: Equatable { case repos, reception, recu(String), envoi(code: String, adresse: String), envoye, echec(String) }
    static let type = "_auratvprefs._tcp", port: UInt16 = 8765
    private(set) var appareils: [Appareil] = []
    private(set) var etape = Etape.repos
    /// Tout ce que la TV a envoyé, réglages compris : indispensable pour lui répondre sans rien effacer chez elle.
    private(set) var recues: Echange.Valeurs?
    @ObservationIgnored private var recuesLe = Date.distantPast
    @ObservationIgnored private var recherche: NWBrowser?
    @ObservationIgnored private var serveur: ServeurLocal?
    @ObservationIgnored private var fin: Task<Void, Never>?

    func chercher() {
        guard recherche == nil else { return }
        let b = NWBrowser(for: .bonjour(type: Self.type, domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] l, _ in
            let a = l.compactMap { r -> Appareil? in if case .service(let n, _, _, _) = r.endpoint { Appareil(nom: n, endroit: r.endpoint) } else { nil } }.sorted { $0.nom < $1.nom }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.appareils = a.filter { !$0.nom.hasPrefix("Aura iPhone") } } }
        }
        b.start(queue: .main); recherche = b
    }
    func arreter() {
        recherche?.cancel(); recherche = nil
        fin?.cancel(); serveur?.arreter(); serveur = nil
        if case .envoi = etape { etape = .repos }
    }
    static func endroit(_ adresse: String) -> NWEndpoint? {
        let p = adresse.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard let h = p.first, h.split(separator: ".").count == 4 else { return nil }
        return .hostPort(host: NWEndpoint.Host(String(h)), port: p.count > 1 ? NWEndpoint.Port(String(p[1])) ?? 8765 : 8765)
    }

    // MARK: recevoir

    func recevoir(_ e: NWEndpoint, code: String, dans m: Magasin) async {
        etape = .reception
        let (statut, corps) = await Self.demander(e, "/prefs?code=\(code)")
        switch statut {
        case 200:
            guard let v = Echange.lire(corps) else { etape = .echec("La réponse de la TV est illisible."); return }
            recues = v; recuesLe = .now
            etape = .recu(await m.recevoir(v))
        case 403: etape = .echec("Ce n'est pas le bon code.")
        case 0: etape = .echec("La TV ne répond pas. Vérifie qu'« Envoyer vers un autre appareil » est toujours ouvert et que l'iPhone est sur le même Wi-Fi.")
        default: etape = .echec("La TV répond \(statut).")
        }
    }
    /// Une demande HTTP à la main : l'adresse vient de Bonjour, pas d'une URL.
    private nonisolated static func demander(_ e: NWEndpoint, _ chemin: String) async -> (Int, Data) {
        await withCheckedContinuation { suite in
            let q = DispatchQueue(label: "io.aura.lecteur.echange"), c = NWConnection(to: e, using: .tcp)
            var tout = Data(), rendu = false
            func finir() {
                guard !rendu else { return }
                rendu = true; c.cancel()
                guard let r = tout.range(of: Data("\r\n\r\n".utf8)) else { suite.resume(returning: (0, Data())); return }
                let tete = String(decoding: tout[..<r.lowerBound], as: UTF8.self)
                suite.resume(returning: (Int(tete.split(separator: " ").dropFirst().first ?? "") ?? 0, Data(tout[r.upperBound...])))
            }
            func lire() { c.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { d, _, fini, err in if let d { tout += d }; if fini || err != nil || tout.count > 20_000_000 { finir() } else { lire() } } }
            c.stateUpdateHandler = { s in
                switch s {
                case .ready: c.send(content: Data("GET \(chemin) HTTP/1.1\r\nHost: aura\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in }); lire()
                case .failed, .cancelled: finir()
                default: break
                }
            }
            q.asyncAfter(deadline: .now() + 12) { finir() }
            c.start(queue: q)
        }
    }

    // MARK: renvoyer

    func envoyer(_ m: Magasin) async {
        guard let recues else { return }
        // La TV remplace tout ce qu'elle a : des données trop vieilles effaceraient ce qui y a changé depuis.
        guard Date.now.timeIntervalSince(recuesLe) < 300 else { self.recues = nil; etape = .echec("Reçois d'abord à nouveau ceux de la TV : ils ont plus de 5 minutes."); return }
        let corps = Echange.ecrire(m.completer(recues)), code = String(Int.random(in: 1000...9999)), faux = Compteur()
        let s = ServeurLocal { ligne in
            let n = faux.valeur >= 5 ? 403 : Echange.reponse(ligne, code: code)
            if n == 200 { DispatchQueue.main.async { MainActor.assumeIsolated { faux.fini?() } } } else if n == 403 { faux.ajouter() }
            return .init(code: n, type: "application/json; charset=utf-8", corps: n == 200 ? corps : Data((n == 403 ? "code faux" : "introuvable").utf8))
        }
        faux.fini = { [weak self, weak m] in
            m?.retenirEchange()
            self?.etape = .envoye
            Task { try? await Task.sleep(for: .seconds(2)); self?.serveur?.arreter(); self?.serveur = nil }
        }
        serveur?.arreter(); serveur = s
        guard let p = await s.demarrer(port: Self.port, annonce: ("Aura iPhone", Self.type)) else { etape = .echec("L'iPhone n'a pas pu ouvrir l'envoi. Autorise « Réseau local » pour Aura dans ses réglages."); return }
        etape = .envoi(code: code, adresse: (Relais.adresseWifi() ?? "?") + ":\(p)")
        fin?.cancel()
        fin = Task { [weak self] in try? await Task.sleep(for: .seconds(300)); if !Task.isCancelled { self?.arreter() } }
    }
    private final class Compteur: @unchecked Sendable {
        private let v = NSLock(); private var n = 0
        var fini: (@MainActor () -> Void)?
        var valeur: Int { v.lock(); defer { v.unlock() }; return n }
        func ajouter() { v.lock(); n += 1; v.unlock() }
    }
}
