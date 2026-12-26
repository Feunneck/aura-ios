import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct AuraWidgets: WidgetBundle {
    var body: some Widget { WidgetNouveautes(); WidgetReprendre(); WidgetDirect(); WidgetTele() }
}
private extension WidgetFamily {
    var taille: TailleWidget { switch self { case .systemSmall: .petit; case .systemMedium: .moyen; case .accessoryRectangular: .ligne; default: .grand } }
}
struct Moment: TimelineEntry { let date: Date; let contenu: ContenuWidgets; var rang = 0; var genre = GenreNouveautes.films }

// MARK: nouveautés

enum GenreNouveautes: String, AppEnum {
    case films, series, deux
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Contenu"
    static let caseDisplayRepresentations: [GenreNouveautes: DisplayRepresentation] = [.films: "Films", .series: "Séries", .deux: "Films et séries"]
}
struct ChoixNouveautes: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Nouveautés"
    static let description = IntentDescription("Ce qui vient d'arriver dans ton abonnement.")
    @Parameter(title: "Montrer", default: .films) var genre: GenreNouveautes
}
struct FilNouveautes: AppIntentTimelineProvider {
    func placeholder(in c: Context) -> Moment { Moment(date: .now, contenu: .exemple) }
    func snapshot(for i: ChoixNouveautes, in c: Context) async -> Moment { Moment(date: .now, contenu: c.isPreview ? .exemple : ContenuWidgets.lire() ?? .exemple, genre: i.genre) }
    func timeline(for i: ChoixNouveautes, in c: Context) async -> Timeline<Moment> {
        let x = ContenuWidgets.lire() ?? ContenuWidgets(), t = Date.now
        // Le petit widget fait défiler les affiches ; les autres montrent tout d'un coup.
        let n = c.family == .systemSmall ? 16 : 1
        return Timeline(entries: (0..<n).map { Moment(date: t.addingTimeInterval(Double($0) * 1800), contenu: x, rang: $0, genre: i.genre) }, policy: .after(t.addingTimeInterval(8 * 3600)))
    }
}
struct WidgetNouveautes: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "nouveautes", intent: ChoixNouveautes.self, provider: FilNouveautes()) { VueMomentNouveautes(moment: $0).containerBackground(for: .widget) { FondWidget() } }
            .configurationDisplayName("Récemment ajoutés").description("Les derniers films ou séries de ton abonnement.").supportedFamilies([.systemSmall, .systemMedium, .systemLarge]).contentMarginsDisabled()
    }
}
private struct VueMomentNouveautes: View {
    let moment: Moment
    @Environment(\.widgetFamily) private var famille
    var body: some View {
        let x = moment.contenu
        let l: [ContenuWidgets.Carte] = switch moment.genre { case .films: x.films; case .series: x.series; case .deux: zip(x.films, x.series).flatMap { [$0, $1] } }
        VueNouveautes(titre: moment.genre == .films ? "Films récemment ajoutés" : moment.genre == .series ? "Séries récemment ajoutées" : "Récemment ajoutés", cartes: l, taille: famille.taille, rang: moment.rang)
    }
}

// MARK: reprendre et direct

struct Fil: TimelineProvider {
    let direct: Bool
    func placeholder(in c: Context) -> Moment { Moment(date: .now, contenu: .exemple) }
    func getSnapshot(in c: Context, completion f: @escaping (Moment) -> Void) { f(Moment(date: .now, contenu: c.isPreview ? .exemple : ContenuWidgets.lire() ?? .exemple)) }
    func getTimeline(in c: Context, completion f: @escaping (Timeline<Moment>) -> Void) {
        let x = ContenuWidgets.lire() ?? ContenuWidgets(), t = Date.now
        guard direct else { f(Timeline(entries: [Moment(date: t, contenu: x)], policy: .after(t.addingTimeInterval(6 * 3600)))); return }
        // Une image à chaque changement de programme, et toutes les vingt minutes pour la barre d'avancement.
        let changements = x.chaines.flatMap { $0.emissions.flatMap { [$0.debut, $0.fin] } }.filter { $0 > t && $0 < t.addingTimeInterval(8 * 3600) }
        let dates = Set([t] + changements + (1...24).map { t.addingTimeInterval(Double($0) * 1200) }).sorted().prefix(70)
        f(Timeline(entries: dates.map { Moment(date: $0, contenu: x) }, policy: .atEnd))
    }
}
struct WidgetReprendre: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "reprendre", provider: Fil(direct: false)) { VueMoment(moment: $0, direct: false).containerBackground(for: .widget) { FondWidget() } }
            .configurationDisplayName("Reprendre").description("Tes films et séries en cours, à l'endroit où tu t'es arrêté.").supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular]).contentMarginsDisabled()
    }
}
struct WidgetDirect: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "direct", provider: Fil(direct: true)) { VueMoment(moment: $0, direct: true).containerBackground(for: .widget) { FondWidget() } }
            .configurationDisplayName("En direct").description("Ce qui passe sur tes chaînes favorites.").supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular]).contentMarginsDisabled()
    }
}
private struct VueMoment: View {
    let moment: Moment
    let direct: Bool
    @Environment(\.widgetFamily) private var famille
    var body: some View {
        if direct { VueDirect(chaines: moment.contenu.chaines, taille: famille.taille, date: moment.date) } else { VueReprendre(cartes: moment.contenu.reprendre, taille: famille.taille) }
    }
}

// MARK: télécommande de la télé

struct WidgetTele: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ActiviteTele.self) { c in
            VueActiviteTele(appareil: c.attributes.appareil, etat: c.state).padding(16).activityBackgroundTint(Color(red: 0.05, green: 0.05, blue: 0.08)).activitySystemActionForegroundColor(.white)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { VueActiviteTele(appareil: c.attributes.appareil, etat: c.state).padding(.top, 4) }
            } compactLeading: { Image(systemName: "tv.and.mediabox").foregroundStyle(Color(red: 0.24, green: 0.84, blue: 0.80)) }
            compactTrailing: { Image(systemName: c.state.enPause ? "pause.fill" : "play.fill").font(.caption2) }
            minimal: { Image(systemName: "tv.and.mediabox").foregroundStyle(Color(red: 0.24, green: 0.84, blue: 0.80)) }
        }
    }
}
