import ActivityKit
import AppIntents
import SwiftUI

/// La télécommande de l'écran verrouillé, pendant une lecture sur la télé.
struct ActiviteTele: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var titre: String
        var detail: String
        var enPause = false
        var charge = false
        var position = 0.0
        /// nil en direct.
        var duree: Double?
        /// Instant où la position a été relevée : la barre avance ensuite toute seule.
        var releve = Date.now
        var debut: Date { releve.addingTimeInterval(-position) }
    }
    var appareil: String
}

enum GesteTele: String, AppEnum {
    case pause, reculer, avancer
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Commande"
    static let caseDisplayRepresentations: [GesteTele: DisplayRepresentation] = [.pause: "Lecture ou pause", .reculer: "Reculer de 10 secondes", .avancer: "Avancer de 10 secondes"]
    /// Posé par l'appli, qui tient la liaison avec la télé.
    @MainActor static var agir: ((GesteTele) -> Void)?
}
struct CommandeTele: LiveActivityIntent {
    static let title: LocalizedStringResource = "Commander la télé"
    static let isDiscoverable = false
    @Parameter(title: "Commande") var geste: GesteTele
    init() {}
    init(_ g: GesteTele) { geste = g }
    @MainActor func perform() async throws -> some IntentResult {
        if let agir = GesteTele.agir { agir(geste) }
        // Aura a été fermée : plus personne ne tient la télé, ces boutons n'ont plus de sens.
        else { for a in Activity<ActiviteTele>.activities { await a.end(nil, dismissalPolicy: .immediate) } }
        return .result()
    }
}

struct VueActiviteTele: View {
    let appareil: String
    let etat: ActiviteTele.ContentState
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "tv.and.mediabox").font(.title3.weight(.semibold)).foregroundStyle(LinearGradient(colors: [Color(red: 0.49, green: 0.36, blue: 0.96), Color(red: 0.24, green: 0.84, blue: 0.80)], startPoint: .leading, endPoint: .trailing))
                VStack(alignment: .leading, spacing: 1) {
                    Text(etat.titre).font(.headline).lineLimit(1)
                    Text(etat.charge ? "Chargement sur \(appareil)" : "\(etat.detail.isEmpty ? "" : etat.detail + " · ")Sur \(appareil)").font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
                Spacer(minLength: 0)
                BoutonsTele(etat: etat)
            }
            BarreActivite(etat: etat)
        }.foregroundStyle(.white)
    }
}
struct BoutonsTele: View {
    let etat: ActiviteTele.ContentState
    var body: some View {
        HStack(spacing: 6) {
            if etat.duree != nil { bouton(.reculer, "gobackward.10", "Reculer de 10 secondes") }
            bouton(.pause, etat.enPause ? "play.fill" : "pause.fill", etat.enPause ? "Lecture" : "Pause")
            if etat.duree != nil { bouton(.avancer, "goforward.10", "Avancer de 10 secondes") }
        }
    }
    private func bouton(_ g: GesteTele, _ i: String, _ n: String) -> some View {
        Button(intent: CommandeTele(g)) { Image(systemName: i).font(.system(size: 18, weight: .semibold)).frame(width: 38, height: 38) }.buttonStyle(.plain).accessibilityLabel(n)
    }
}
struct BarreActivite: View {
    let etat: ActiviteTele.ContentState
    var body: some View {
        if let d = etat.duree, d > 0 {
            Group {
                if etat.enPause || etat.charge { ProgressView(value: min(1, max(0, etat.position / d))) }
                else { ProgressView(timerInterval: etat.debut...etat.debut.addingTimeInterval(d), countsDown: false, label: { EmptyView() }, currentValueLabel: { EmptyView() }) }
            }.tint(Color(red: 0.24, green: 0.84, blue: 0.80))
        }
    }
}
