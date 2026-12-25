import SwiftUI

/// Onglets Films et Séries : des rangées par rayon, ou une grille quand on choisit un rayon.
struct CatalogueView: View {
    let type: TypeContenu
    @Environment(Magasin.self) private var magasin
    @State private var rayon: String?
    @State private var tri = TriOeuvres.ajout
    /// Trié hors de l'écran : 13 000 titres ne doivent pas bloquer le doigt.
    @State private var grille: [Oeuvre]?

    private var categories: [Categorie] { type == .films ? magasin.vitrine.films.map(\.categorie) : magasin.vitrine.series.map(\.categorie) }
    var body: some View {
        let v = magasin.vitrine, films = type == .films
        ScrollViewReader { defile in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24, pinnedViews: .sectionHeaders) {
                    Section {
                        if magasin.manques.contains(films ? "les films" : "les séries"), !magasin.chargement { Avertissement(texte: "\(films ? "Les films" : "Les séries") n'ont pas pu être mis à jour.") { Task { await magasin.actualiser() } } }
                        if magasin.partiel || categories.isEmpty {
                            if magasin.partiel || magasin.chargement { ProgressView().controlSize(.large).frame(maxWidth: .infinity).padding(70) }
                            else { Vide(icone: films ? "film" : "rectangle.stack", titre: films ? "Aucun film" : "Aucune série", texte: "Ton abonnement n'en propose pas, ou les catégories sont masquées dans les réglages.") }
                        } else if let rayon {
                            if let grille { GrilleOeuvres(oeuvres: grille, rayon: "cat-" + rayon).padding(.horizontal, 14) }
                            else { ProgressView().controlSize(.large).frame(maxWidth: .infinity).padding(70) }
                        } else {
                            RangeeOeuvres(titre: "Nouveautés", oeuvres: films ? v.filmsRecents.map(Oeuvre.film) : v.seriesRecentes.map(Oeuvre.serie), largeur: 150)
                            RangeeOeuvres(titre: films ? "Les mieux notés" : "Les mieux notées", oeuvres: films ? v.filmsNotes.map(Oeuvre.film) : v.seriesNotees.map(Oeuvre.serie))
                            if films { ForEach(v.films) { r in rangee(r.categorie, r.elements.prefix(20).map(Oeuvre.film), r.elements.count) } }
                            else { ForEach(v.series) { r in rangee(r.categorie, r.elements.prefix(20).map(Oeuvre.serie), r.elements.count) } }
                        }
                    } header: {
                        RangeeFiltres(actif: rayon ?? "une") {
                            Pastille(texte: "À la une", active: rayon == nil) { rayon = nil }.id("une")
                            Pastille(texte: "Catalogue", icone: "square.grid.2x2.fill", active: rayon == "tout") { rayon = "tout" }.id("tout")
                            ForEach(categories) { c in Pastille(texte: c.nom, active: rayon == c.id) { rayon = c.id }.id(c.id) }
                        }.padding(.vertical, 5).background { FondCale() }
                    }.id("haut")
                }.padding(.bottom, 24)
            }.onChange(of: rayon) { defile.scrollTo("haut", anchor: .top) }
        }
        .navigationTitle(films ? "Films" : "Séries").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if rayon != nil { ToolbarItem(placement: .topBarLeading) { Menu { Picker("Trier", selection: $tri) { ForEach(TriOeuvres.allCases, id: \.self) { Text($0.rawValue).tag($0) } } } label: { Image(systemName: "arrow.up.arrow.down") }.accessibilityLabel("Trier") } }
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { BoutonDiffusion().frame(width: 36, height: 36) } }
        .refreshable { await Task { await magasin.actualiser() }.value }
        .sensoryFeedback(.selection, trigger: rayon)
        .onChange(of: rayon) { grille = nil }
        .task(id: "\(rayon ?? "")|\(tri.rawValue)|\(magasin.vitrine.numero)") {
            guard let rayon else { return }
            let v = magasin.vitrine, t = type, ordre = tri
            let l = await Task.detached(priority: .userInitiated) { ordre.appliquer(v.oeuvres(t, rayon == "tout" ? nil : rayon)) }.value
            if !Task.isCancelled { grille = l }
        }
    }
    private func rangee(_ c: Categorie, _ l: [Oeuvre], _ total: Int) -> some View {
        RangeeOeuvres(titre: c.nom, oeuvres: l, tout: total > l.count ? .rayon(type, c.id) : nil)
    }
}

struct RechercheView: View {
    @Environment(Lecteur.self) private var lecteur
    @Environment(Magasin.self) private var magasin
    @State private var texte = ""
    @State private var trouve = Vitrine.Trouvailles()
    @State private var toutes = false
    @State private var emissions: [Magasin.Emission] = []
    @State private var fiche: Poste?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if texte.trimmingCharacters(in: .whitespaces).isEmpty { suggestions }
                else if trouve.vide, emissions.isEmpty { Vide(icone: "magnifyingglass", titre: "Rien pour « \(texte) »", texte: "Essaie avec moins de lettres ou un seul mot.").padding(.top, 40) }
                else {
                    if trouve.approche { Label("Résultats proches de « \(texte) »", systemImage: "wand.and.stars").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 18) }
                    if !trouve.postes.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Chaînes").titreSection().padding(.horizontal, 4)
                            ForEach(trouve.postes.prefix(toutes ? 60 : 6)) { p in LignePoste(poste: p) { fiche = p } }
                            if !toutes, trouve.postes.count > 6 { Button("Voir les \(min(60, trouve.postes.count)) chaînes") { withAnimation { toutes = true } }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44) }
                        }.padding(.horizontal, 14)
                    }
                    RangeeOeuvres(titre: "Films", oeuvres: trouve.films.map(Oeuvre.film))
                    RangeeOeuvres(titre: "Séries", oeuvres: trouve.series.map(Oeuvre.serie))
                    if !emissions.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("À la télé").titreSection().padding(.horizontal, 4)
                            ForEach(emissions.prefix(20)) { LigneEmission(emission: $0) { fiche = $0 } }
                        }.padding(.horizontal, 14)
                    }
                }
            }.padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Recherche")
        .searchable(text: $texte, prompt: "Chaînes, films, séries").onSubmit(of: .search) { magasin.retenirRecherche(texte) }
        .onChange(of: lecteur.presente) { if lecteur.presente { magasin.retenirRecherche(texte) } }.autocorrectionDisabled()
        .task(id: texte) {
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            await magasin.attendreTout()
            guard !Task.isCancelled else { return }
            let v = magasin.vitrine, t = texte
            let r = await Task.detached(priority: .userInitiated) { v.chercher(t) }.value
            if !Task.isCancelled { trouve = r; toutes = false }
            let e = await magasin.chercherEmissions(t)
            if !Task.isCancelled { emissions = e }
        }
        .sheet(item: $fiche) { ChaineView(poste: $0) }
    }
    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 26) {
            if !magasin.recherches.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("Récentes").titreSection(); Spacer(); Button("Effacer") { magasin.oublierRecherches() }.font(.subheadline).foregroundStyle(.white.opacity(0.6)).frame(minHeight: 44) }.padding(.horizontal, 18)
                    ScrollView(.horizontal) { HStack(spacing: 8) { ForEach(magasin.recherches, id: \.self) { r in Pastille(texte: r, icone: "clock", active: false) { texte = r } } }.padding(.horizontal, 18) }.scrollIndicators(.hidden)
                }
            }
            if !magasin.tendances.isEmpty { RangeeTop(oeuvres: magasin.tendances) }
            RangeeOeuvres(titre: "À découvrir", oeuvres: magasin.vitrine.une, largeur: 138)
            RangeeOeuvres(titre: "Les mieux notés", oeuvres: magasin.vitrine.filmsNotes.map(Oeuvre.film))
        }
    }
}

/// Une émission trouvée dans le guide : on la regarde si elle passe, sinon on pose un rappel.
struct LigneEmission: View {
    let emission: Magasin.Emission
    let infos: (Poste) -> Void
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    var body: some View {
        let g = emission.programme, p = emission.poste, t = Horloge.partage.t, direct = g.debut <= t && g.fin > t
        HStack(spacing: 13) {
            Button { if direct { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion).poste(p) } else { infos(p) } } label: {
                HStack(spacing: 13) {
                    LogoChaine(poste: p, largeur: 64, hauteur: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(g.titre).font(.subheadline.weight(.bold)).lineLimit(2).multilineTextAlignment(.leading)
                        Text(direct ? "En ce moment sur \(p.nom)" : "\(quand(g.debut)) · \(p.nom)").font(.caption).foregroundStyle(direct ? Color.direct : .white.opacity(0.6)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if g.debut > t.addingTimeInterval(180) { BoutonRappel(poste: p, programme: g, compact: true) }
        }.padding(10).surface(14).foregroundStyle(.white)
    }
    private func quand(_ d: Date) -> String {
        let c = Calendar.current
        return (c.isDateInToday(d) ? "Aujourd'hui" : c.isDateInTomorrow(d) ? "Demain" : d.formatted(.dateTime.weekday(.wide).day().locale(Locale(identifier: "fr_FR"))).capitalized) + " à " + d.heure
    }
}
