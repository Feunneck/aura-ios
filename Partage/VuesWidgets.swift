import SwiftUI
import UIKit
import WidgetKit

/// Les widgets tels qu'ils s'affichent, partagés avec la page « Widgets » de l'appli.
enum TailleWidget { case petit, moyen, grand, ligne }

private enum Teintes {
    static let fond = LinearGradient(colors: [Color(red: 0.13, green: 0.10, blue: 0.24), Color(red: 0.045, green: 0.05, blue: 0.066)], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let aura = LinearGradient(colors: [Color(red: 0.55, green: 0.38, blue: 0.98), Color(red: 0.22, green: 0.85, blue: 0.80)], startPoint: .leading, endPoint: .trailing)
    static func deux(_ g: Int) -> [Color] { let h = Double(abs(g &* 83) % 360) / 360; return [Color(hue: h, saturation: 0.6, brightness: 0.62), Color(hue: (h + 0.1).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: 0.26)] }
}
/// Le logo : une éclipse, deux cercles décalés. Mêmes proportions que l'icône.
struct Halo: Shape {
    func path(in r: CGRect) -> Path {
        let R = min(r.width, r.height) / 2, i = R * 230 / 350, d = R * 38 / 350, c = CGPoint(x: r.midX, y: r.midY)
        var p = Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R))
        p.addEllipse(in: CGRect(x: c.x + d - i, y: c.y - d - i, width: 2 * i, height: 2 * i))
        return p
    }
}
extension LinearGradient {
    static let halo = LinearGradient(stops: [.init(color: Color(red: 0.220, green: 0.851, blue: 0.800), location: 0.10), .init(color: Color(red: 0.384, green: 0.616, blue: 0.890), location: 0.52), .init(color: Color(red: 0.549, green: 0.380, blue: 0.980), location: 0.90)], startPoint: UnitPoint(x: 0.15, y: 0.85), endPoint: UnitPoint(x: 0.85, y: 0.15))
}
struct FondWidget: View { var body: some View { Teintes.fond } }

struct ImageWidget: View {
    let nom: String?
    let titre: String
    let graine: Int
    var ajustee = false
    var body: some View {
        if let nom, let u = ContenuWidgets.dossier?.appending(path: nom), let i = UIImage(contentsOfFile: u.path) {
            if ajustee { Image(uiImage: i).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFit() }
            else { Color.clear.overlay { Image(uiImage: i).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill() }.clipped() }
        } else {
            LinearGradient(colors: Teintes.deux(graine), startPoint: .top, endPoint: .bottom)
                .overlay(alignment: .bottomLeading) { Text(titre).font(.system(size: 12, weight: .heavy, design: .rounded)).foregroundStyle(.white).lineLimit(3).minimumScaleFactor(0.7).padding(7) }
        }
    }
}
private struct Jauge: View {
    let valeur: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) { Capsule().fill(.white.opacity(0.22)); Capsule().fill(Teintes.aura).frame(width: max(4, g.size.width * min(1, valeur))) }
        }.frame(height: 4)
    }
}
private struct Titre: View {
    let texte: String
    let icone: String
    var body: some View {
        HStack(spacing: 6) { Image(systemName: icone).font(.system(size: 11, weight: .bold)).foregroundStyle(Teintes.aura); Text(texte).font(.system(size: 13, weight: .bold, design: .rounded)); Spacer(minLength: 0); Halo().fill(LinearGradient.halo, style: FillStyle(eoFill: true)).frame(width: 15, height: 15).accessibilityHidden(true) }.foregroundStyle(.white)
    }
}
private struct Rien: View {
    let texte: String
    var body: some View {
        VStack(spacing: 6) { Image(systemName: "play.circle").font(.title2).foregroundStyle(Teintes.aura); Text(texte).font(.caption).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.7)) }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
private func lien(_ s: String) -> URL { URL(string: s) ?? URL(string: "aura://accueil")! }

struct VueNouveautes: View {
    let titre: String
    let cartes: [ContenuWidgets.Carte]
    let taille: TailleWidget
    /// Petit widget : l'affiche du moment, qui change au fil de la journée.
    var rang = 0
    var body: some View {
        if cartes.isEmpty { Rien(texte: "Ouvre Aura pour remplir ce widget.").padding(12) }
        else if taille == .petit {
            let c = cartes[rang % cartes.count]
            ImageWidget(nom: c.image, titre: "", graine: c.graine)
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 1) { Text("NOUVEAU").font(.system(size: 9, weight: .heavy)).foregroundStyle(Teintes.aura); Text(c.titre).font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white).lineLimit(2) }.padding(13)
                }
                .widgetURL(lien(c.lien))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Titre(texte: titre, icone: "sparkles")
                let n = taille == .grand ? 2 : 1
                ForEach(0..<n, id: \.self) { r in
                    HStack(spacing: 8) {
                        ForEach(0..<4, id: \.self) { i in
                            let k = r * 4 + i
                            if k < cartes.count {
                                let c = cartes[k]
                                Link(destination: lien(c.lien)) {
                                    ImageWidget(nom: c.image, titre: c.titre, graine: c.graine).frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }.accessibilityLabel(c.titre)
                            } else { Color.clear.frame(maxWidth: .infinity) }
                        }
                    }
                }
            }.padding(13)
        }
    }
}

struct VueReprendre: View {
    let cartes: [ContenuWidgets.Carte]
    let taille: TailleWidget
    var body: some View {
        if cartes.isEmpty { Rien(texte: taille == .ligne ? "Rien à reprendre" : "Ce que tu commences dans Aura apparaîtra ici.").padding(taille == .ligne ? 0 : 12) }
        else {
            switch taille {
            case .ligne:
                let c = cartes[0]
                VStack(alignment: .leading, spacing: 3) {
                    Label("Reprendre", systemImage: "play.fill").font(.caption2.weight(.semibold)).opacity(0.7)
                    Text(c.titre).font(.headline).lineLimit(1)
                    if c.avancement > 0 { Gauge(value: min(1, c.avancement)) { Text(c.detail) }.gaugeStyle(.accessoryLinearCapacity).labelsHidden() } else { Text(c.detail).font(.caption).lineLimit(1) }
                }.frame(maxWidth: .infinity, alignment: .leading).widgetURL(lien(c.lien))
            case .petit:
                let c = cartes[0]
                ImageWidget(nom: c.image, titre: "", graine: c.graine)
                    .overlay { LinearGradient(colors: [.clear, .black.opacity(0.88)], startPoint: .top, endPoint: .bottom) }
                    .overlay(alignment: .topTrailing) { Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white).padding(11) }
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 4) { Text(c.titre).font(.system(size: 14, weight: .bold, design: .rounded)).lineLimit(2); Text(c.detail).font(.caption2).opacity(0.75).lineLimit(1); if c.avancement > 0 { Jauge(valeur: c.avancement) } }.foregroundStyle(.white).padding(13)
                    }
                    .widgetURL(lien(c.lien))
            default:
                VStack(alignment: .leading, spacing: 8) {
                    Titre(texte: "Reprendre", icone: "play.fill")
                    HStack(spacing: 9) {
                        ForEach(0..<3, id: \.self) { i in
                            if i < cartes.count {
                                let c = cartes[i]
                                Link(destination: lien(c.lien)) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ImageWidget(nom: c.image, titre: "", graine: c.graine).frame(maxWidth: .infinity, maxHeight: .infinity).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                            .overlay(alignment: .bottom) { if c.avancement > 0 { Jauge(valeur: c.avancement).padding(6) } }
                                        Text(c.titre).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                                        Text(c.detail).font(.system(size: 10)).opacity(0.65).lineLimit(1)
                                    }.foregroundStyle(.white)
                                }
                            } else { Color.clear.frame(maxWidth: .infinity) }
                        }
                    }
                }.padding(13)
            }
        }
    }
}

struct VueDirect: View {
    let chaines: [ContenuWidgets.Chaine]
    let taille: TailleWidget
    let date: Date
    var body: some View {
        if chaines.isEmpty { Rien(texte: "Ajoute des chaînes favorites dans Aura.").padding(taille == .ligne ? 0 : 12) }
        else {
            switch taille {
            case .ligne:
                let c = chaines[0], e = c.emission(date)
                VStack(alignment: .leading, spacing: 3) {
                    Label(c.nom, systemImage: "tv").font(.caption2.weight(.semibold)).opacity(0.7).lineLimit(1)
                    Text(e?.titre ?? "En direct").font(.headline).lineLimit(1)
                    if let e { ProgressView(timerInterval: e.debut...e.fin, countsDown: false).labelsHidden() }
                }.frame(maxWidth: .infinity, alignment: .leading).widgetURL(lien(c.lien))
            case .petit:
                let c = chaines[0], e = c.emission(date)
                VStack(alignment: .leading, spacing: 4) {
                    ImageWidget(nom: c.image, titre: c.nom, graine: c.id, ajustee: true).frame(width: 64, height: 40).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Spacer(minLength: 0)
                    Text(c.nom).font(.caption2.weight(.semibold)).opacity(0.65).lineLimit(1)
                    Text(e?.titre ?? "En direct").font(.system(size: 14, weight: .bold, design: .rounded)).lineLimit(2)
                    if let e { Jauge(valeur: date.timeIntervalSince(e.debut) / max(1, e.fin.timeIntervalSince(e.debut))) }
                }.foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(13).widgetURL(lien(c.lien))
            default:
                VStack(alignment: .leading, spacing: taille == .grand ? 10 : 7) {
                    Titre(texte: "En direct", icone: "dot.radiowaves.left.and.right")
                    ForEach(chaines.prefix(taille == .grand ? 6 : 3)) { c in
                        let e = c.emission(date), s = c.emissions.first { $0.debut >= e?.fin ?? date }
                        Link(destination: lien(c.lien)) {
                            HStack(spacing: 10) {
                                ImageWidget(nom: c.image, titre: "", graine: c.id, ajustee: true).frame(width: 46, height: taille == .grand ? 34 : 28).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 5) {
                                        Text(e?.titre ?? "En direct").font(.system(size: 13, weight: .bold)).lineLimit(1)
                                        Spacer(minLength: 0)
                                        if let e { Text(e.fin, format: .dateTime.hour().minute()).font(.system(size: 11).monospacedDigit()).opacity(0.6) }
                                    }
                                    Text(taille == .grand ? s.map { "Ensuite : \($0.titre)" } ?? c.nom : c.nom).font(.system(size: 11)).opacity(0.6).lineLimit(1)
                                }
                            }.foregroundStyle(.white).frame(maxHeight: .infinity)
                        }
                    }
                }.padding(13)
            }
        }
    }
}
