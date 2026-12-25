import SwiftUI
import UIKit

/// L'heure partagée par les écrans : les programmes avancent tout seuls, même après deux heures sur la même chaîne.
@MainActor @Observable
final class Horloge {
    static let partage = Horloge()
    /// Avance toutes les trente secondes.
    private(set) var t = Date.now
    /// Change toutes les cinq minutes : le moment de vérifier qu'il reste des programmes à montrer.
    private(set) var tranche = 0

    private init() {
        avancer()
        let m = Timer(timeInterval: 30, repeats: true) { _ in MainActor.assumeIsolated { Horloge.partage.avancer() } }
        m.tolerance = 3
        RunLoop.main.add(m, forMode: .common)
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Horloge.partage.avancer() } }
    }
    private func avancer() {
        t = .now
        let n = Int(t.timeIntervalSince1970 / 300)
        if n != tranche { tranche = n }
    }
}

/// Le menu d'un appui long sur une affiche ; à part, pour que seules les cartes ouvertes suivent la liste.
struct MenuListe: View {
    let oeuvre: Oeuvre
    @Environment(Magasin.self) private var magasin
    var body: some View {
        let dedans = magasin.estDansListe(oeuvre)
        Button(dedans ? "Retirer de ma liste" : "Ajouter à ma liste", systemImage: dedans ? "checkmark" : "plus") { magasin.basculerListe(oeuvre) }
        if case .film(let f) = oeuvre {
            let vu = magasin.vus.contains(oeuvre.id)
            Button(vu ? "Marquer comme non vu" : "Marquer comme vu", systemImage: vu ? "eye.slash" : "eye") { magasin.marquerVu(f, !vu) }
        }
    }
}
