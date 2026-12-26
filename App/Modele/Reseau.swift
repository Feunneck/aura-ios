import Foundation
import Network
import Observation

/// L'état du réseau de l'iPhone, pour tous les écrans. « En ligne » ne dit pas que le serveur répond.
@MainActor @Observable final class Reseau {
    static let partage = Reseau()
    private(set) var enLigne = true
    /// 4G, 5G, partage de connexion ou mode données réduites : on évite les gros téléchargements.
    @ObservationIgnored private(set) var cher = false
    private(set) var cellulaire = false
    @ObservationIgnored private var connu = false
    @ObservationIgnored private let moniteur = NWPathMonitor()

    /// iOS met un instant à dire si l'on est en Wi-Fi.
    func attendre() async { for _ in 0..<20 where !connu && enLigne { try? await Task.sleep(for: .milliseconds(50)) } }

    private init() {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-horsligne") { enLigne = false; return }
        #endif
        moniteur.pathUpdateHandler = { p in
            let oui = p.status != .unsatisfied, cher = p.isExpensive || p.isConstrained, mobile = p.isExpensive
            Task { @MainActor in
                Reseau.partage.cher = cher; Reseau.partage.connu = true
                if Reseau.partage.cellulaire != mobile { Reseau.partage.cellulaire = mobile }
                if Reseau.partage.enLigne != oui { Reseau.partage.enLigne = oui; if oui { Images.partage.oublierEchecs() } }
            }
        }
        moniteur.start(queue: DispatchQueue(label: "io.aura.lecteur.chemin"))
    }
}
