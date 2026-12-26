import SwiftUI

/// Calendrier du football, du rugby, du basket et de la F1, avec la chaîne qui diffuse.
struct SportView: View {
    @Environment(SportMagasin.self) private var sport
    @Environment(Magasin.self) private var magasin
    @AppStorage("sport.filtre") private var filtre = "tous"
    @State private var ouvert: Match?

    var body: some View {
        let l = sport.matchs.filter { (filtre == "tous" || $0.discipline.rawValue == filtre) && $0.etat != .reporte && ($0.etat != .fini || Calendar.current.isDateInToday($0.debut)) && ($0.etat == .fini || $0.enCours() || $0.debut > .now) }
        let direct = l.filter { $0.enCours() }.sorted { Calendrier.rang($0.competition) < Calendrier.rang($1.competition) }
        let jours = Dictionary(grouping: l.filter { !$0.enCours() }) { Calendar.current.startOfDay(for: $0.debut) }.sorted { $0.key < $1.key }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10, pinnedViews: .sectionHeaders) {
                RangeeFiltres(actif: filtre) {
                    Pastille(texte: "Tous", active: filtre == "tous") { filtre = "tous" }.id("tous")
                    ForEach(Discipline.allCases, id: \.self) { d in Pastille(texte: d.nom, icone: d.icone, active: filtre == d.rawValue) { filtre = d.rawValue }.id(d.rawValue) }
                }
                if !direct.isEmpty { Section { ForEach(direct) { carte($0) } } header: { titre("En direct", point: true) } }
                ForEach(jours, id: \.key) { j, m in Section { ForEach(m) { carte($0) } } header: { titre(nom(j)) } }
                if l.isEmpty {
                    if sport.charge || !sport.muet && sport.matchs.isEmpty { ProgressView("Chargement du calendrier…").frame(maxWidth: .infinity).padding(60) }
                    else { Vide(icone: "sportscourt", titre: sport.muet ? "Calendrier injoignable" : "Pas de match prévu", texte: sport.muet ? "Vérifie ta connexion, puis tire vers le bas." : "Rien d'annoncé dans les prochains jours.") }
                }
            }.padding(.bottom, 24)
        }
        .refreshable { await sport.actualiser(); await sport.ouvrir(magasin) }
        .task {
            await sport.ouvrir(magasin)
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)); if !Task.isCancelled, !magasin.demo { await sport.scores() } }
        }
        .sheet(item: $ouvert) { MatchView(match: $0) }
    }
    private func carte(_ m: Match) -> some View { Button { ouvert = m } label: { CarteMatch(match: m) }.buttonStyle(Enfonce()).padding(.horizontal, 14).accessibilityIdentifier("match-\(m.id)") }
    private func titre(_ t: String, point: Bool = false) -> some View {
        HStack(spacing: 8) { if point { Circle().fill(Color.direct).frame(width: 8, height: 8) }; Text(t).titreSection(); Spacer() }.padding(.horizontal, 18).padding(.vertical, 7).background { FondCale() }
    }
    private func nom(_ j: Date) -> String {
        if Calendar.current.isDateInToday(j) { return "Aujourd'hui" }
        if Calendar.current.isDateInTomorrow(j) { return "Demain" }
        let t = j.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "fr_FR")))
        return t.prefix(1).uppercased() + t.dropFirst()
    }
}

private struct Blason: View {
    let image: String?
    let nom: String
    var taille: CGFloat = 34
    @State private var i: UIImage?
    var body: some View {
        Group {
            if let i { Image(uiImage: i).resizable().scaledToFit() }
            else { Text(nom.prefix(3).uppercased()).font(.system(size: taille * 0.31, weight: .heavy, design: .rounded)).frame(width: taille, height: taille).background(Color(hue: Double(nom.unicodeScalars.reduce(0) { $0 &+ Int($1.value) * 37 } % 360) / 360, saturation: 0.5, brightness: 0.5), in: Circle()) }
        }.frame(width: taille, height: taille).accessibilityHidden(true).task(id: image) { if let image { i = await Images.partage.charger(image, 200) } }
    }
}

struct CarteMatch: View {
    let match: Match
    var compacte = false
    @Environment(SportMagasin.self) private var sport
    var body: some View {
        let direct = match.enCours(), l = sport.chaines(match)
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                Image(systemName: match.discipline.icone).font(.caption2)
                Text(match.competition).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer()
                if let t = match.libelle { Text(t).font(.caption.weight(.heavy)).foregroundStyle(direct ? Color.direct : .white.opacity(0.6)) } else { Text(match.debut.heure).font(.caption.weight(.heavy).monospacedDigit()) }
            }.foregroundStyle(.white.opacity(0.65))
            if match.equipes { equipe(match.domicile, match.logoDomicile, match.scoreDomicile, match.scoreExterieur); equipe(match.exterieur, match.logoExterieur, match.scoreExterieur, match.scoreDomicile) }
            else { Text(match.titre).font(.headline).lineLimit(2, reservesSpace: compacte) }
            if match.etat != .fini {
                HStack(spacing: 6) {
                    Image(systemName: "tv").font(.caption2)
                    Text(sport.trouvees[match.id]?.nom ?? diffuseurs ?? (l.isEmpty ? "Diffuseur inconnu" : l[0].nom)).font(.caption).lineLimit(1)
                }.foregroundStyle(l.isEmpty ? .white.opacity(0.6) : Color.turquoise)
            }
        }
        .padding(14).frame(width: compacte ? 236 : nil).frame(maxWidth: compacte ? nil : .infinity, alignment: .leading).surface(18).foregroundStyle(.white)
    }
    private var diffuseurs: String? { let n = Diffuseur.pour(match).map(\.nom); return n.isEmpty ? nil : n.joined(separator: " ou ") }
    private func equipe(_ n: String, _ logo: String?, _ s: Int?, _ autre: Int?) -> some View {
        HStack(spacing: 10) {
            Blason(image: logo, nom: n, taille: 28)
            Text(n).font(.headline).lineLimit(1)
            Spacer()
            if let s { Text("\(s)").font(.title3.weight(.black).monospacedDigit()).foregroundStyle(match.etat == .fini && s < autre ?? 0 ? .white.opacity(0.45) : .white) }
        }
    }
}

struct RangeeSport: View {
    let ouvrir: () -> Void
    @Environment(SportMagasin.self) private var sport
    @Environment(Magasin.self) private var magasin
    @State private var ouvert: Match?
    var body: some View {
        let l = sport.matchs.filter { $0.enCours() || ($0.etat == .avenir && $0.debut > .now && $0.debut < .now.addingTimeInterval(86400)) }
            .sorted { ($0.enCours() ? 0 : 1, Calendrier.rang($0.competition), $0.debut) < ($1.enCours() ? 0 : 1, Calendrier.rang($1.competition), $1.debut) }.prefix(12)
        VStack(alignment: .leading, spacing: 10) {
            if !l.isEmpty {
                Text("Sport du jour").titreSection().padding(.horizontal, 18)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 12) { ForEach(l) { m in Button { ouvert = m } label: { CarteMatch(match: m, compacte: true) }.buttonStyle(Enfonce()) } }.padding(.horizontal, 18).scrollTargetLayout()
                }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
            }
        }
        .task { await sport.ouvrir(magasin) }
        .sheet(item: $ouvert) { MatchView(match: $0) }
    }
}

/// Un match : les chaînes possibles, ou un rappel.
private struct MatchView: View {
    let match: Match
    @Environment(SportMagasin.self) private var sport
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    @Environment(Rappels.self) private var rappels
    @Environment(\.dismiss) private var fermer
    var body: some View {
        @Bindable var rappels = rappels
        let l = Array(sport.chaines(match).prefix(14)), id = "match-" + match.id, noms = Diffuseur.pour(match).map(\.nom).joined(separator: " ou ")
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                CarteMatch(match: match)
                Text(match.debut.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "fr_FR"))) + " à " + match.debut.heure).font(.subheadline).foregroundStyle(.white.opacity(0.65))
                if match.etat == .avenir, match.debut > .now.addingTimeInterval(180) {
                    Button { if rappels.existe(id) { rappels.retirer(id) } else { Task { await rappels.ajouter(id: id, titre: match.titre, detail: "Le match commence dans deux minutes" + (l.first.map { " sur \($0.nom)" } ?? ""), debut: match.debut, poste: l.first?.id, match: match.id) } } } label: {
                        Label(rappels.existe(id) ? "Rappel prévu" : "Me le rappeler", systemImage: rappels.existe(id) ? "bell.fill" : "bell").font(.headline).frame(maxWidth: .infinity, minHeight: 48).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.white)
                    }.buttonStyle(Enfonce())
                }
                if l.isEmpty { Text(noms.isEmpty ? "Je ne sais pas quelle chaîne diffuse ce match." : "Diffusé sur \(noms), absent de ton abonnement.").font(.subheadline).foregroundStyle(.secondary) }
                else {
                    Text(sport.trouvees[match.id] == nil ? "Chaînes possibles" : "À regarder sur").titreSection().padding(.top, 6)
                    ForEach(l) { p in
                        Button {
                            fermer()
                            let j = Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion)
                            Task { try? await Task.sleep(for: .milliseconds(550)); j.poste(p) }
                        } label: {
                            HStack(spacing: 13) {
                                LogoChaine(poste: p, largeur: 72, hauteur: 48)
                                VStack(alignment: .leading, spacing: 3) { Text(p.nom).font(.subheadline.weight(.bold)); Text(magasin.programmesConnus(p).first?.titre ?? p.qualites.joined(separator: " · ")).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
                                Spacer()
                                if p.id == sport.trouvees[match.id]?.id { Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.turquoise) }
                                Image(systemName: "play.fill").foregroundStyle(.white.opacity(0.7))
                            }.padding(10).surface(14).foregroundStyle(.white)
                        }.buttonStyle(Enfonce())
                    }
                }
            }.padding(18).padding(.top, 10)
        }
        .background { FondAura() }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .alert("Notifications refusées", isPresented: $rappels.refus) {
            Button("Ouvrir les réglages") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            Button("Plus tard", role: .cancel) {}
        } message: { Text("Autorise les notifications d'Aura pour recevoir tes rappels.") }
    }
}
