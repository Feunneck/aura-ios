import Foundation
import Network
import Observation

/// L'état du réseau de l'iPhone, pour tous les écrans. « En ligne » ne dit pas que le serveur répond.
@MainActor @Observable final class Reseau {
    static let partage = Reseau()
    private(set) var enLigne = true
    /// 4G, 5G, partage de connexion ou mode données réduites : on évite les gros téléchargements.
    @ObservationIgnored private(set) var cher = false
    @ObservationIgnored private let moniteur = NWPathMonitor()

    private init() {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-horsligne") { enLigne = false; return }
        #endif
        moniteur.pathUpdateHandler = { p in
            let oui = p.status != .unsatisfied, cher = p.isExpensive || p.isConstrained
            Task { @MainActor in
                Reseau.partage.cher = cher
                if Reseau.partage.enLigne != oui { Reseau.partage.enLigne = oui }
            }
        }
        moniteur.start(queue: DispatchQueue(label: "io.aura.lecteur.chemin"))
    }
}
