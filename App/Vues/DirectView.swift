import SwiftUI

struct DirectView: View {
    enum Vue: String, CaseIterable { case chaines = "Chaînes", guide = "Guide", sport = "Sport" }
    enum Moment: String, CaseIterable { case maintenant = "En ce moment", ensuite = "Ensuite", soir = "Ce soir" }
    @Environment(Magasin.self) private var magasin
    @State private var moment = Moment.maintenant
    @State private var rayon: String?
    @State private var fiche: Poste?
    @State private var trier = false
    @State private var vue = Vue.chaines
    @State private var jour = 0
    @State private var choisir = false

    var body: some View {
        let v = magasin.vitrine
        let choix = rayon ?? (magasin.postesFavoris.isEmpty ? v.direct.first?.id : "favoris")
        let postes = choix == "favoris" ? magasin.postesFavoris : choix == "recents" ? magasin.postesRecents : v.direct.first { $0.id == choix }?.elements ?? []
        Group {
            switch vue {
            case .chaines: liste(v, choix, postes)
            case .guide: VStack(spacing: 0) { HStack(spacing: 0) { pastilles(v, choix); menuJour }.padding(.vertical, 5); if magasin.partiel { ProgressView().controlSize(.large).frame(maxHeight: .infinity) } else { let j = min(jour, magasin.joursGuide); GuideView(postes: postes, jour: j).id("\(choix ?? "")-\(j)") } }
            case .sport: SportView()
            }
        }
        .navigationTitle("Direct").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Selecteur(choix: Vue.allCases.map { ($0, $0.rawValue) }, actif: $vue) }
            if vue == .chaines, choix == "favoris", magasin.postesFavoris.count > 1 { ToolbarItem(placement: .topBarLeading) { Button { trier = true } label: { Image(systemName: "arrow.up.arrow.down") }.accessibilityLabel("Trier les favoris") } }
            ToolbarItem(placement: .topBarTrailing) { BoutonDiffusion().frame(width: 36, height: 36) }
        }
        .sheet(item: $fiche) { ChaineView(poste: $0) }
        .sheet(isPresented: $trier) { TriFavoris() }
        .sheet(isPresented: $choisir) { ChoixRayon(titre: "Catégories de chaînes", memoire: "direct", lignes: v.direct.map { ChoixRayon.Ligne(id: $0.id, nom: $0.categorie.nom, nombre: $0.elements.count) }, choix: $rayon) }
        .sensoryFeedback(.selection, trigger: rayon).sensoryFeedback(.selection, trigger: moment)
    }

    private func liste(_ v: Vitrine, _ choix: String?, _ postes: [Poste]) -> some View {
        ScrollViewReader { defile in
            ScrollView {
                LazyVStack(spacing: 10, pinnedViews: .sectionHeaders) {
                    Section {
                        AvisReseau(marge: 14)
                        // Au lancement, seules les favorites et les récentes sont déjà complètes.
                        let attend = magasin.partiel && choix != "favoris" && choix != "recents"
                        if attend { ProgressView().controlSize(.large).padding(60) } else if postes.isEmpty { vide(choix) }
                        ForEach(attend ? [] : postes) { p in LignePoste(poste: p, moment: moment) { fiche = p } }.padding(.horizontal, 14)
                    } header: { filtres(v, choix) }
                    .id("haut")
                }.padding(.bottom, 24)
            }
            .onChange(of: rayon) { defile.scrollTo("haut", anchor: .top) }
        }
        .refreshable { await Task { await magasin.actualiser() }.value }
    }

    /// Le jour tient dans un menu, comme le moment dans la liste des chaînes.
    @ViewBuilder private var menuJour: some View {
        if magasin.joursGuide > 0 {
            Menu { Picker("Jour", selection: $jour) { ForEach(0...magasin.joursGuide, id: \.self) { Text(GuideView.nom($0)).tag($0) } } } label: {
                HStack(spacing: 5) { Image(systemName: "calendar"); if jour > 0 { Text(GuideView.nom(jour)).lineLimit(1) }; Image(systemName: "chevron.down").font(.system(size: 9, weight: .black)) }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(jour == 0 ? .white : .black).padding(.horizontal, 12).frame(height: 38)
                    .background(jour == 0 ? AnyShapeStyle(Color.white.opacity(0.10)) : AnyShapeStyle(LinearGradient.aura), in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("Jour").accessibilityValue(GuideView.nom(jour)).padding(.leading, 8).padding(.trailing, 14)
        }
    }
    private func filtres(_ v: Vitrine, _ choix: String?) -> some View {
        HStack(spacing: 0) {
            pastilles(v, choix)
            // Un seul étage de filtres : le moment tient dans un menu, à droite.
            Menu { Picker("Moment", selection: $moment) { ForEach(Moment.allCases, id: \.self) { Text($0.rawValue).tag($0) } } } label: {
                HStack(spacing: 5) { Image(systemName: "clock"); if moment != .maintenant { Text(moment.rawValue).lineLimit(1) }; Image(systemName: "chevron.down").font(.system(size: 9, weight: .black)) }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(moment == .maintenant ? .white : .black).padding(.horizontal, 12).frame(height: 38)
                    .background(moment == .maintenant ? AnyShapeStyle(Color.white.opacity(0.10)) : AnyShapeStyle(LinearGradient.aura), in: Capsule()).frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("Moment").accessibilityValue(moment.rawValue).accessibilityIdentifier("moment").padding(.leading, 8).padding(.trailing, 14)
        }.padding(.vertical, 5).background { FondCale() }
    }
    private func pastilles(_ v: Vitrine, _ choix: String?) -> some View {
        HStack(spacing: 0) {
        Button { choisir = true } label: { BoutFiltres(icone: "list.bullet") }.buttonStyle(Enfonce()).padding(.leading, 10).accessibilityLabel("Toutes les catégories").accessibilityIdentifier("toutes")
        RangeeFiltres(actif: choix ?? "", marge: 8) {
            Pastille(texte: "Favoris", icone: "heart.fill", active: choix == "favoris") { rayon = "favoris" }.id("favoris")
            if !magasin.recents.isEmpty { Pastille(texte: "Récentes", icone: "clock.fill", active: choix == "recents") { rayon = "recents" }.id("recents") }
            ForEach(v.direct) { r in Pastille(texte: r.categorie.nom, active: choix == r.id) { rayon = r.id }.id(r.id) }
        }
        }
    }
    @ViewBuilder private func vide(_ choix: String?) -> some View {
        if choix == "favoris" { Vide(icone: "heart", titre: "Pas encore de favori", texte: "Touche le « i » d'une chaîne, puis le cœur. Un appui long sur la chaîne marche aussi.") }
        else if magasin.chargement { ProgressView().controlSize(.large).padding(60) }
        else { Vide(icone: "tv.slash", titre: "Aucune chaîne ici", texte: "Tire vers le bas pour actualiser.") }
    }
}

struct LignePoste: View {
    let poste: Poste
    var moment = DirectView.Moment.maintenant
    let infos: () -> Void
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    @State private var programmes: [Programme] = []

    private var t: Date { Horloge.partage.t }
    private var montre: Programme? {
        switch moment {
        case .maintenant: programmes.first { $0.debut <= t && $0.fin > t }
        case .ensuite: programmes.first { $0.debut > t }
        case .soir: { let s = Date.soiree(t); return programmes.first { $0.debut <= s && $0.fin > s } }()
        }
    }
    var body: some View {
        let p = montre
        HStack(spacing: 4) {
            Button { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion).poste(poste) } label: {
                HStack(spacing: 13) {
                    LogoChaine(poste: poste, largeur: 84, hauteur: 58)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(poste.nom).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                            if let q = poste.qualites.first { Etiquette(texte: q) }
                            if poste.archive > 0 { Label("Revoir", systemImage: "gobackward").labelStyle(.titleAndIcon).font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color.turquoise.opacity(0.85)).fixedSize().accessibilityLabel("Rediffusion possible") }
                        }
                        Text(p?.titre ?? (moment == .maintenant ? "En direct" : "Programme non communiqué")).font(.subheadline.weight(.bold)).lineLimit(1).foregroundStyle(p == nil && moment != .maintenant ? .secondary : .primary)
                        if let p {
                            if moment == .maintenant { Barre(valeur: p.avancement(a: t)).padding(.vertical, 3) }
                            Text(moment == .maintenant ? "jusqu'à \(p.fin.heure) · \(p.reste(t))" : p.horaire).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(Enfonce()).accessibilityIdentifier("chaine-\(poste.id)")
            Button(action: infos) { Image(systemName: "info.circle").font(.system(size: 19)).foregroundStyle(.white.opacity(0.55)).frame(width: 44, height: 58) }.accessibilityLabel("Programme de \(poste.nom)")
        }
        .padding(.leading, 11).padding(.vertical, 10).surface(18)
        .contextMenu {
            Button(magasin.estFavori(poste) ? "Retirer des favoris" : "Ajouter aux favoris", systemImage: magasin.estFavori(poste) ? "heart.slash" : "heart") { magasin.basculerFavori(poste) }
            Button("Voir le programme", systemImage: "calendar", action: infos)
            if poste.variantes.count > 1 {
                Menu("Choisir la qualité") { ForEach(poste.variantes) { x in Button(x.libelle) { magasin.choisir(x, poste); Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion).poste(poste, variante: x.id) } } }
            }
        }
        .task(id: "\(poste.id)-\(Horloge.partage.tranche)") {
            programmes = magasin.programmesConnus(poste)
            // Pendant un défilement rapide, on n'interroge pas le serveur pour des lignes déjà parties.
            if programmes.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            if !Task.isCancelled { programmes = await magasin.programmes(poste) }
        }
    }
}

private struct TriFavoris: View {
    @Environment(Magasin.self) private var magasin
    @Environment(\.dismiss) private var fermer
    var body: some View {
        NavigationStack {
            List {
                ForEach(magasin.postesFavoris) { p in HStack(spacing: 12) { LogoChaine(poste: p, largeur: 56, hauteur: 38); Text(p.nom).fontWeight(.semibold) } }
                    .onMove { magasin.deplacerFavoris($0, $1) }
                    .onDelete { i in let l = magasin.postesFavoris; i.forEach { magasin.basculerFavori(l[$0]) } }
            }
            .environment(\.editMode, .constant(.active)).navigationTitle("Mes favoris").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Terminé") { fermer() } }
        }
    }
}

/// Grille d'une chaîne : ce qui passe, ce qui vient, et ce qu'on peut revoir.
struct ChaineView: View {
    let poste: Poste
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    @Environment(\.dismiss) private var fermer
    @State private var programmes: [Programme] = []
    @State private var charge = false
    @State private var jour = Calendar.current.startOfDay(for: .now)
    @State private var ouvert: Date?
    @Environment(Rappels.self) private var rappels

    var body: some View {
        let jours = Array(Set(programmes.map { Calendar.current.startOfDay(for: $0.debut) })).sorted()
        let duJour = programmes.filter { Calendar.current.isDate($0.debut, inSameDayAs: jour) }
        ScrollViewReader { defile in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 14) {
                        LogoChaine(poste: poste, largeur: 96, hauteur: 64)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(poste.nom).font(.title2.weight(.heavy)).lineLimit(2)
                            HStack(spacing: 5) { ForEach(poste.qualites, id: \.self) { Etiquette(texte: $0) } }
                        }
                        Spacer(minLength: 34)
                    }.padding(.bottom, 16)
                    HStack(spacing: 10) {
                        BoutonLecture(texte: "Regarder") { fermer(); apres { $0.poste(poste) } }
                        Button { magasin.basculerFavori(poste) } label: {
                            Image(systemName: magasin.estFavori(poste) ? "heart.fill" : "heart").font(.title3).foregroundStyle(magasin.estFavori(poste) ? Color.direct : .white).frame(width: 56, height: 50).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                        }.accessibilityLabel("Favori")
                    }.padding(.bottom, 14)
                    if poste.archive > 0, let p = programmes.first(where: { $0.debut <= .now && $0.fin > .now }), p.debutServeur != nil {
                        Button { fermer(); apres { $0.rediffusion(poste, p) } } label: { Label("Reprendre « \(p.titre) » depuis le début", systemImage: "backward.end.fill").font(.subheadline.weight(.semibold)).lineLimit(1).frame(maxWidth: .infinity, minHeight: 46).background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 13)).foregroundStyle(.white) }.buttonStyle(Enfonce()).padding(.bottom, 14)
                    }
                    if jours.count > 1 {
                        RangeeFiltres(actif: jour, marge: 1) { ForEach(jours, id: \.self) { j in Pastille(texte: nom(j), active: j == jour) { jour = j }.id(j) } }.padding(.bottom, 8)
                    }
                    if !charge { ProgressView().frame(maxWidth: .infinity).padding(40) }
                    else if duJour.isEmpty { Vide(icone: "calendar", titre: "Pas de programme", texte: "Ton fournisseur ne communique pas la grille de cette chaîne.") }
                    ForEach(duJour) { ligne($0).id($0.id) }
                }.padding(18)
            }
            // Une bande sous la croix : ce qui défile ne passe plus dessous.
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 44).background(.ultraThinMaterial).mask { LinearGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }.allowsHitTesting(false) }
            .task {
                programmes = await magasin.grille(poste); charge = true
                // La liste se mesure au fur et à mesure : un second passage tombe juste.
                for n in [80, 250] {
                    try? await Task.sleep(for: .milliseconds(n))
                    defile.scrollTo(jour, anchor: .center)
                    if let p = duJourAvant() { defile.scrollTo(p, anchor: .center) }
                }
            }
        }
        // La grille s'ouvre sur l'heure en cours : glisser la fait défiler, ce bouton la ferme.
        .overlay(alignment: .topTrailing) {
            Button { fermer() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white).frame(width: 34, height: 34).background(Color.carte, in: Circle()).overlay { Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1) }.frame(width: 48, height: 48).contentShape(Rectangle()) }
                .buttonStyle(Enfonce()).padding(.top, 4).padding(.trailing, 8).accessibilityLabel("Fermer").accessibilityIdentifier("fermer-fiche")
        }
        .background { FondAura() }.presentationDetents([.large]).presentationDragIndicator(.visible)
    }
    private func duJourAvant() -> Date? { programmes.filter { Calendar.current.isDateInToday($0.debut) }.count > 8 ? programmes.first { $0.fin > .now }?.id : nil }
    private func nom(_ j: Date) -> String {
        if Calendar.current.isDateInToday(j) { return "Aujourd'hui" }
        if Calendar.current.isDateInYesterday(j) { return "Hier" }
        if Calendar.current.isDateInTomorrow(j) { return "Demain" }
        return j.formatted(.dateTime.weekday(.abbreviated).day().locale(Locale(identifier: "fr_FR"))).capitalized
    }
    private func apres(_ f: @escaping (Jouer) -> Void) {
        let j = Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion)
        // Le lecteur ne peut s'ouvrir qu'une fois cette fiche refermée ; déjà ouvert, il change de contenu.
        Task { try? await Task.sleep(for: .milliseconds(lecteur.presente ? 50 : 550)); f(j) }
    }
    private func ligne(_ p: Programme) -> some View {
        let enCours = p.debut <= .now && p.fin > .now, passe = p.fin <= .now, revoir = p.rejouable && passe, deplie = revoir || !p.resume.isEmpty || p.debut > .now.addingTimeInterval(180)
        return VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy) { ouvert = ouvert == p.id ? nil : p.id } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(p.debut.heure).font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(enCours ? Color.turquoise : .white.opacity(0.6)).frame(width: 48, alignment: .leading)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(p.titre).font(.body.weight(enCours ? .bold : .medium)).multilineTextAlignment(.leading)
                        if enCours { Barre(valeur: p.avancement(), hauteur: 3) }
                        Text(enCours ? "Jusqu'à \(p.fin.heure)" : Int(p.fin.timeIntervalSince(p.debut)).dureeLisible).font(.caption).foregroundStyle(.white.opacity(0.5))
                        if ouvert == p.id, !p.resume.isEmpty { Text(p.resume).font(.subheadline).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.leading) }
                    }
                    Spacer(minLength: 0)
                    if rappels.existe(Rappels.cle(poste, p.debut)) { Image(systemName: "bell.fill").foregroundStyle(Color.turquoise).accessibilityLabel("Rappel prévu") }
                    if revoir { Image(systemName: "gobackward").foregroundStyle(Color.turquoise).accessibilityLabel("Rediffusion possible") }
                    if deplie { Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.4)).rotationEffect(.degrees(ouvert == p.id ? 180 : 0)).accessibilityHidden(true) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if ouvert == p.id, revoir { BoutonLecture(texte: "Revoir", icone: "gobackward") { fermer(); apres { $0.rediffusion(poste, p) } }.padding(.leading, 62) }
            if ouvert == p.id, p.debut > .now.addingTimeInterval(180) { BoutonRappel(poste: poste, programme: p).padding(.leading, 62) }
        }
        .padding(.vertical, 12).opacity(passe && !revoir ? 0.45 : 1)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.07)).frame(height: 1) }
    }
}

/// Rappel ponctuel, ou chaque semaine à la même heure.
struct BoutonRappel: View {
    let poste: Poste
    let programme: Programme
    var compact = false
    @Environment(Rappels.self) private var rappels
    var body: some View {
        @Bindable var rappels = rappels
        let id = Rappels.cle(poste, programme.debut), mis = rappels.existe(id)
        Menu {
            if mis { Button("Retirer le rappel", systemImage: "bell.slash", role: .destructive) { rappels.retirer(id) } }
            else {
                Button("Cette fois", systemImage: "bell") { mettre(id, false) }
                Button("Chaque semaine", systemImage: "repeat") { mettre(id, true) }
            }
        } label: {
            if compact { Image(systemName: mis ? "bell.fill" : "bell").foregroundStyle(mis ? Color.turquoise : .white.opacity(0.7)).frame(width: 40, height: 44).contentShape(Rectangle()).accessibilityLabel(mis ? "Rappel prévu" : "Me le rappeler") }
            else { Label(mis ? "Rappel prévu" : "Me le rappeler", systemImage: mis ? "bell.fill" : "bell").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(minHeight: 44).background(.white.opacity(0.12), in: Capsule()).foregroundStyle(.white) }
        }
        .alert("Notifications refusées", isPresented: $rappels.refus) {
            Button("Ouvrir les réglages") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
            Button("Plus tard", role: .cancel) {}
        } message: { Text("Autorise les notifications d'Aura pour recevoir tes rappels.") }
    }
    private func mettre(_ id: String, _ chaque: Bool) {
        Task { await rappels.ajouter(id: id, titre: programme.titre, detail: "Dans deux minutes sur \(poste.nom)", debut: programme.debut, poste: poste.id, chaque: chaque) }
    }
}

/// Grille horaire : les chaînes en lignes, le temps en colonnes.
struct GuideView: View {
    let postes: [Poste]
    let jour: Int
    @State private var fiche: Poste?
    private var origine: Date {
        // Aujourd'hui part de maintenant ; les autres jours, de 6 h du matin.
        if jour == 0 { return Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 / 1800).rounded(.down) * 1800) }
        let c = Calendar.current
        return c.date(byAdding: .hour, value: 6, to: c.date(byAdding: .day, value: jour, to: c.startOfDay(for: .now))!)!
    }
    static let minute: CGFloat = 3.6, colonne: CGFloat = 82, heures = 20, ligne: CGFloat = 66

    var body: some View {
        VStack(spacing: 0) {
            grille
        }
        .sheet(item: $fiche) { ChaineView(poste: $0) }
    }
    static func nom(_ j: Int) -> String {
        if j < 2 { return j == 0 ? "Maintenant" : "Demain" }
        return Calendar.current.date(byAdding: .day, value: j, to: .now)!.formatted(.dateTime.weekday(.abbreviated).day().locale(Locale(identifier: "fr_FR"))).capitalized
    }
    private var grille: some View {
        let origine = origine
        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(postes) { p in LigneGuide(poste: p, origine: origine) { fiche = p } }
            }
            .padding(.top, 34).padding(.bottom, 24)
            .frame(width: Self.colonne + CGFloat(Self.heures * 60) * Self.minute, alignment: .leading)
            // Derrière les cases, pour ne pas barrer le titre des programmes en cours.
            .background(alignment: .topLeading) {
                if jour == 0 { Rectangle().fill(Color.turquoise).frame(width: 2).padding(.top, 28).offset(x: Self.colonne + CGFloat(Horloge.partage.t.timeIntervalSince(origine) / 60) * Self.minute - 1).allowsHitTesting(false) }
            }
            .overlay(alignment: .topLeading) { heures(origine).visualEffect { c, g in c.offset(y: max(0, -g.frame(in: .scrollView).minY)) } }
        }
        .scrollIndicators(.hidden).defaultScrollAnchor(.topLeading)
    }
    private func heures(_ origine: Date) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<Self.heures * 2, id: \.self) { i in
                Text(origine.addingTimeInterval(Double(i) * 1800).heure).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.65)).offset(x: Self.colonne + CGFloat(i * 30) * Self.minute + 4)
                    .opacity(jour == 0 && abs(origine.addingTimeInterval(Double(i) * 1800 + 240).timeIntervalSince(Horloge.partage.t)) < 720 ? 0 : 1)
            }
            // L'heure qu'il est, posée sur la règle.
            if jour == 0 { Text(Horloge.partage.t.heure).font(.caption.weight(.heavy).monospacedDigit()).foregroundStyle(.black).padding(.horizontal, 7).frame(height: 21).background(Color.turquoise, in: Capsule()).fixedSize().frame(width: 0).offset(x: Self.colonne + CGFloat(Horloge.partage.t.timeIntervalSince(origine) / 60) * Self.minute, y: 2) }
        }.frame(width: Self.colonne + CGFloat(Self.heures * 60) * Self.minute, height: 28, alignment: .leading).background { FondCale() }
    }
}
private struct LigneGuide: View {
    let poste: Poste
    let origine: Date
    let infos: () -> Void
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    @State private var programmes: [Programme] = []
    var body: some View {
        ZStack(alignment: .topLeading) {
            if programmes.isEmpty { RoundedRectangle(cornerRadius: 10).fill(Color.carte.opacity(0.4)).overlay(alignment: .leading) { Text(poste.nom).font(.caption).foregroundStyle(.secondary).padding(.leading, 12) }.padding(.leading, GuideView.colonne) }
            ForEach(programmes) { p in
                let a = max(0, p.debut.timeIntervalSince(origine) / 60), b = min(Double(GuideView.heures * 60), p.fin.timeIntervalSince(origine) / 60)
                if b > a {
                    let t = Horloge.partage.t, direct = p.debut <= t && p.fin > t, l = CGFloat(b - a) * GuideView.minute - 4
                    Button { if direct { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion).poste(poste) } else { infos() } } label: {
                        // Trop étroite pour un titre lisible, la case reste vide : un appui ouvre le programme.
                        VStack(alignment: .leading, spacing: 3) { if l > 40 { Text(p.titre).font(.footnote.weight(direct ? .bold : .semibold)).lineLimit(l > 150 ? 1 : 2); Text(l > 110 ? p.horaire : p.debut.heure).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.65)).lineLimit(1) } }
                            // Le titre d'un long programme reste à l'écran tant que sa case y est.
                            .visualEffect { c, g in let x = g.frame(in: .scrollView).minX; return c.offset(x: min(max(0, GuideView.colonne + 9 - x), max(0, l - g.size.width - 18))) }
                            .padding(.horizontal, l > 40 ? 9 : 0).frame(width: max(6, l), height: GuideView.ligne, alignment: .leading).clipped()
                            .background(direct ? AnyShapeStyle(LinearGradient(colors: [.violet.opacity(0.55), .violet.opacity(0.3)], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(Color.carte), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            // Opaque, pour que le trait de l'heure ne barre pas le titre.
                            .background(Color.anthracite, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(direct ? 0.18 : 0.07), lineWidth: 1) }.foregroundStyle(.white).accessibilityLabel("\(p.titre), \(p.horaire)")
                    }.buttonStyle(Enfonce()).offset(x: GuideView.colonne + CGFloat(a) * GuideView.minute)
                }
            }
            Button(action: infos) { LogoChaine(poste: poste, largeur: 66, hauteur: 46).frame(width: GuideView.colonne, height: GuideView.ligne).background(Color.anthracite) }.buttonStyle(.plain).accessibilityLabel("Programme de \(poste.nom)")
                .visualEffect { c, g in c.offset(x: max(0, -g.frame(in: .scrollView).minX)) }
        }
        .frame(height: GuideView.ligne)
        .task(id: "\(poste.id)-\(Horloge.partage.tranche)") {
            if origine < .now { programmes = magasin.programmesConnus(poste) }
            if programmes.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            if !Task.isCancelled { programmes = await magasin.programmes(poste, de: origine, a: origine.addingTimeInterval(Double(GuideView.heures) * 3600)) }
        }
    }
}
