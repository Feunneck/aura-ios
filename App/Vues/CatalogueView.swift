import SwiftUI

/// Onglets Films et Séries : des rangées par rayon, ou une grille quand on choisit un rayon.
struct CatalogueView: View {
    let type: TypeContenu
    @Environment(Magasin.self) private var magasin
    @State private var rayon: String?
    @AppStorage private var tri: TriOeuvres
    @State private var filtre: FiltreOeuvres = []
    @State private var choisir = false
    init(type: TypeContenu) { self.type = type; _tri = AppStorage(wrappedValue: .ajout, "tri-" + type.rawValue) }

    private var categories: [Categorie] { type == .films ? magasin.vitrine.films.map(\.categorie) : magasin.vitrine.series.map(\.categorie) }
    var body: some View {
        let v = magasin.vitrine, films = type == .films
        ScrollViewReader { defile in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24, pinnedViews: .sectionHeaders) {
                    Section {
                        if !Reseau.partage.enLigne { AvisReseau() }
                        else if magasin.manques.contains(films ? "les films" : "les séries"), !magasin.chargement { Avertissement(texte: "\(films ? "Les films" : "Les séries") n'ont pas pu être mis à jour.") { Task { await magasin.actualiser() } } }
                        if magasin.partiel || categories.isEmpty {
                            if magasin.partiel || magasin.chargement { ProgressView().controlSize(.large).frame(maxWidth: .infinity).padding(70) }
                            else { Vide(icone: films ? "film" : "rectangle.stack", titre: films ? "Aucun film" : "Aucune série", texte: "Ton abonnement n'en propose pas, ou les catégories sont masquées dans les réglages.") }
                        } else if let rayon {
                            GrilleTriee(type: type, rayon: rayon, prefixe: "cat-", tri: tri, filtre: $filtre).id(rayon)
                        } else {
                            RangeeOeuvres(titre: "Nouveautés", oeuvres: films ? v.filmsRecents.map(Oeuvre.film) : v.seriesRecentes.map(Oeuvre.serie), largeur: 150)
                            RangeeOeuvres(titre: films ? "Les mieux notés" : "Les mieux notées", oeuvres: films ? v.filmsNotes.map(Oeuvre.film) : v.seriesNotees.map(Oeuvre.serie))
                            if films { ForEach(v.films) { r in rangee(r.categorie, r.elements.prefix(20).map(Oeuvre.film), r.elements.count) } }
                            else { ForEach(v.series) { r in rangee(r.categorie, r.elements.prefix(20).map(Oeuvre.serie), r.elements.count) } }
                        }
                    } header: {
                        HStack(spacing: 0) {
                        Button { choisir = true } label: { BoutFiltres(icone: "list.bullet") }.buttonStyle(Enfonce()).padding(.leading, 10).accessibilityLabel("Toutes les catégories").accessibilityIdentifier("toutes")
                        RangeeFiltres(actif: rayon ?? "une", marge: 8) {
                            Pastille(texte: "À la une", active: rayon == nil) { rayon = nil }.id("une")
                            Pastille(texte: "Catalogue", icone: "square.grid.2x2.fill", active: rayon == "tout") { rayon = "tout" }.id("tout")
                            ForEach(categories) { c in Pastille(texte: c.nom, active: rayon == c.id) { rayon = c.id }.id(c.id) }
                        }
                        if rayon != nil { MenuTri(type: type, tri: $tri, filtre: $filtre).padding(.trailing, 10) }
                        }.padding(.vertical, 5).background { FondCale() }
                    }.id("haut")
                }.padding(.bottom, 24)
            }.onChange(of: rayon) { defile.scrollTo("haut", anchor: .top) }
        }
        .navigationTitle(films ? "Films" : "Séries").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $choisir) {
            let l = films ? magasin.vitrine.films.map { ChoixRayon.Ligne(id: $0.id, nom: $0.categorie.nom, nombre: $0.elements.count) } : magasin.vitrine.series.map { ChoixRayon.Ligne(id: $0.id, nom: $0.categorie.nom, nombre: $0.elements.count) }
            ChoixRayon(titre: films ? "Catégories de films" : "Catégories de séries", memoire: type.rawValue, lignes: l, choix: $rayon)
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { BoutonDiffusion().frame(width: 36, height: 36) } }
        .refreshable { await Task { await magasin.actualiser() }.value }
        .sensoryFeedback(.selection, trigger: rayon)
        // La catégorie ouverte vient d'être masquée dans les réglages.
        .onChange(of: magasin.vitrine.numero) { if let r = rayon, r != "tout", !magasin.partiel, !categories.contains(where: { $0.id == r }) { rayon = nil } }
        .onChange(of: rayon) { if rayon == nil { filtre = [] } }
    }
    private func rangee(_ c: Categorie, _ l: [Oeuvre], _ total: Int) -> some View {
        RangeeOeuvres(titre: c.nom, oeuvres: l, tout: total > l.count ? .rayon(type, c.id) : nil)
    }
}

/// Une catégorie entière : compteur, tri et filtres, d'où qu'on vienne.
struct GrilleTriee: View {
    let type: TypeContenu
    let rayon: String
    let prefixe: String
    let tri: TriOeuvres
    @Binding var filtre: FiltreOeuvres
    @Environment(Magasin.self) private var magasin
    /// Trié hors de l'écran : 13 000 titres ne doivent pas bloquer le doigt.
    @State private var grille: [Oeuvre]?
    var body: some View {
        // Un simple empilement : la grille à l'intérieur reste paresseuse.
        VStack(alignment: .leading, spacing: 14) {
            if let grille {
                let mots = type == .films ? "film" : "série", nombre = grille.count.formatted(.number.locale(Locale(identifier: "fr_FR")))
                HStack(spacing: 10) {
                    Text(nombre + " " + mots + (grille.count > 1 ? "s" : "")).accessibilityIdentifier("compte")
                    Spacer()
                    if !filtre.isEmpty { Button("Tout afficher") { filtre = [] }.fontWeight(.semibold).foregroundStyle(Color.turquoise).frame(minHeight: 44) }
                }.font(.subheadline).foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 18).frame(height: 26)
                if grille.isEmpty, !filtre.isEmpty { Vide(icone: "line.3.horizontal.decrease.circle", titre: "Aucun titre avec ces filtres", texte: "Retire un filtre pour en voir plus.") }
                GrilleOeuvres(oeuvres: grille, rayon: prefixe + rayon).padding(.horizontal, 14)
            } else { ProgressView().controlSize(.large).frame(maxWidth: .infinity).padding(70) }
        }
        .task(id: "\(tri.rawValue)|\(magasin.vitrine.numero)|\(filtre.rawValue)|\(filtre.contains(.nonVus) ? magasin.vus.hashValue : 0)") {
            let v = magasin.vitrine, t = type, r = rayon == "tout" ? nil : rayon, ordre = tri, garde = filtre, vus = magasin.vus
            let l = await Task.detached(priority: .userInitiated) { ordre.appliquer(garde.appliquer(v.oeuvres(t, r), vus: vus)) }.value
            if !Task.isCancelled { grille = l }
        }
    }
}
struct MenuTri: View {
    let type: TypeContenu
    @Binding var tri: TriOeuvres
    @Binding var filtre: FiltreOeuvres
    /// Dans la barre de titre, le système dessine déjà le rond.
    var barre = false
    var body: some View {
        Menu {
            Picker("Trier", selection: $tri) { ForEach(TriOeuvres.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            Section("Ne garder que") {
                if type == .films { bascule("Pas encore vus", .nonVus) }
                bascule("En 4K", .quatreK); bascule("Depuis \(String(FiltreOeuvres.annee))", .recents); bascule("Notés 7 et plus", .notes)
            }.menuActionDismissBehavior(.disabled)
        } label: { if barre { Image(systemName: "line.3.horizontal.decrease").foregroundStyle(filtre.isEmpty ? .white : Color.turquoise) } else { BoutFiltres(icone: "line.3.horizontal.decrease", actif: !filtre.isEmpty) } }
            .accessibilityLabel("Trier et filtrer").accessibilityValue(filtre.isEmpty ? "" : "Filtres actifs").accessibilityIdentifier("trier")
    }
    private func bascule(_ t: String, _ f: FiltreOeuvres) -> some View {
        Toggle(t, isOn: Binding(get: { filtre.contains(f) }, set: { if $0 { filtre.insert(f) } else { filtre.remove(f) } }))
    }
}

struct RechercheView: View {
    @Environment(Lecteur.self) private var lecteur
    @Environment(Magasin.self) private var magasin
    @State private var texte = ""
    @State private var trouve = Vitrine.Trouvailles()
    @State private var genre = Genre.tout
    private enum Genre: String, CaseIterable { case tout = "Tout", chaines = "Chaînes", films = "Films", series = "Séries" }
    @State private var emissions: [Magasin.Emission] = []
    @State private var fiche: Poste?
    @State private var trouvees: (texte: String, liste: [Tmdb.Personne]) = ("", [])
    /// Jamais les acteurs de la frappe précédente.
    private var personnes: [Tmdb.Personne] { trouvees.texte == texte ? trouvees.liste : [] }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if texte.trimmingCharacters(in: .whitespaces).isEmpty { suggestions }
                else if trouve.vide, emissions.isEmpty, personnes.isEmpty { Vide(icone: "magnifyingglass", titre: "Rien pour « \(texte) »", texte: "Essaie avec moins de lettres ou un seul mot.").padding(.top, 40) }
                else {
                    if trouve.approche { Label("Résultats proches de « \(texte) »", systemImage: "wand.and.stars").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 18) }
                    Selecteur(choix: Genre.allCases.map { ($0, $0.rawValue) }, actif: $genre).frame(maxWidth: .infinity)
                    if vide { Vide(icone: "magnifyingglass", titre: "Rien ici pour « \(texte) »", texte: "Regarde dans « Tout » : il y a des résultats ailleurs.") }
                    if !trouve.postes.isEmpty, genre == .tout || genre == .chaines {
                        // Paresseux : une ligne interroge le guide dès qu'elle existe.
                        LazyVStack(alignment: .leading, spacing: 10) {
                            Text("Chaînes").titreSection().padding(.horizontal, 4)
                            ForEach(trouve.postes.prefix(genre == .chaines ? 300 : 6)) { p in LignePoste(poste: p) { fiche = p } }
                            suite(.chaines, 6, trouve.nbPostes, "chaînes")
                        }.padding(.horizontal, 14)
                    }
                    bloc(.films, trouve.films.map(Oeuvre.film), trouve.nbFilms, "films")
                    bloc(.series, trouve.series.map(Oeuvre.serie), trouve.nbSeries, "séries")
                    if !personnes.isEmpty, genre == .tout {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Acteurs et réalisateurs").titreSection().padding(.horizontal, 18)
                            ScrollView(.horizontal) { LazyHStack(alignment: .top, spacing: 14) { ForEach(personnes) { PortraitPersonne(personne: $0) } }.padding(.horizontal, 18) }.scrollIndicators(.hidden)
                        }
                    }
                    if !emissions.isEmpty, genre == .tout || genre == .chaines {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("À la télé").titreSection().padding(.horizontal, 4)
                            ForEach(emissions.prefix(20)) { LigneEmission(emission: $0) { fiche = $0 } }
                        }.padding(.horizontal, 14)
                    }
                }
            }.padding(.vertical, 12)
        }
        .onChange(of: texte) { if texte.isEmpty { genre = .tout } }
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Recherche")
        .searchable(text: $texte, prompt: "Chaînes, films, séries").onSubmit(of: .search) { magasin.retenirRecherche(texte) }
        .onChange(of: lecteur.presente) { if lecteur.presente { magasin.retenirRecherche(texte) } }.autocorrectionDisabled()
        .task(id: "\(texte)|\(genre.rawValue)") {
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            await magasin.attendreTout()
            guard !Task.isCancelled else { return }
            let v = magasin.vitrine, t = texte, max = genre == .tout ? 60 : 300
            let r = await Task.detached(priority: .userInitiated) { v.chercher(t, max: max) }.value
            if !Task.isCancelled { trouve = r }
            let e = await magasin.chercherEmissions(t)
            if !Task.isCancelled { emissions = e }
            // Un nom de personne demande au moins trois lettres, et une pause dans la frappe.
            guard let tmdb = magasin.tmdb, t.trimmingCharacters(in: .whitespaces).count >= 3 else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let g = await tmdb.personnes(t)
            if !Task.isCancelled { trouvees = (t, g) }
        }
        .sheet(item: $fiche) { ChaineView(poste: $0) }
    }
    private var vide: Bool {
        switch genre { case .tout: false; case .chaines: trouve.postes.isEmpty && emissions.isEmpty; case .films: trouve.films.isEmpty; case .series: trouve.series.isEmpty }
    }
    /// Neuf affiches dans « Tout », jusqu'à trois cents dans l'onglet du genre.
    @ViewBuilder private func bloc(_ g: Genre, _ l: [Oeuvre], _ total: Int, _ nom: String) -> some View {
        if !l.isEmpty, genre == .tout || genre == g {
            HStack { Text(g.rawValue).titreSection(); Spacer(); Text(total.formatted(.number.locale(Locale(identifier: "fr_FR")))).font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.5)) }.padding(.horizontal, 18).padding(.bottom, -14)
            GrilleOeuvres(oeuvres: genre == .tout ? Array(l.prefix(9)) : l, rayon: "recherche", legende: true).padding(.horizontal, 14)
            suite(g, 9, total, nom).padding(.vertical, -12)
        }
    }
    @ViewBuilder private func suite(_ g: Genre, _ montres: Int, _ total: Int, _ nom: String) -> some View {
        if genre == .tout, total > montres {
            Button("Voir les \(total.formatted(.number.locale(Locale(identifier: "fr_FR")))) \(nom)") { withAnimation(.snappy) { genre = g } }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("suite-" + nom)
        } else if genre == g, total > 300 { Text("Les 300 premiers sur \(total.formatted(.number.locale(Locale(identifier: "fr_FR")))). Ajoute un mot pour préciser.").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 8) }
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
