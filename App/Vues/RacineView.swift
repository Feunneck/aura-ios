import SwiftUI

/// Une étape dans la navigation ; `depuis` relie la fiche à l'affiche touchée pour l'effet de zoom.
enum Etape: Hashable {
    case fiche(Oeuvre, depuis: String)
    case rayon(TypeContenu, String)
    case liste
    case reglages
    case categories(TypeContenu)
    case rangees
    case personne(Tmdb.Personne)
    case service
    case telechargements
    case echange
    case widgets
}

struct RacineView: View {
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    @Environment(Navigation.self) private var navigation

    var body: some View {
        @Bindable var lecteur = lecteur
        @Bindable var diffusion = diffusion
        @Bindable var navigation = navigation
        TabView(selection: $navigation.onglet) {
            Tab("Accueil", systemImage: "house.fill", value: 0) { Pile(accueil: true) { AccueilView(onglet: $navigation.onglet) } }
            Tab("Direct", systemImage: "tv.fill", value: 1) { Pile { DirectView() } }
            Tab("Films", systemImage: "film.fill", value: 2) { Pile { CatalogueView(type: .films) } }
            Tab("Séries", systemImage: "rectangle.stack.fill", value: 3) { Pile { CatalogueView(type: .series) } }
            Tab("Recherche", systemImage: "magnifyingglass", value: 4, role: .search) { Pile { RechercheView() } }
        }
        .overlay { MiniLecteur() }
        .fullScreenCover(isPresented: $lecteur.presente) { LecteurView() }
        .sheet(isPresented: $diffusion.telecommande) { TelecommandeView() }
        .task(id: diffusion.etat == .fini) {
            // La télé enchaîne les épisodes, comme l'iPhone.
            guard diffusion.etat == .fini, let m = diffusion.media, m.suivant != nil else { return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion).suivant(m) }
        }
        // Un mini-lecteur oublié en pause garderait la seule connexion de l'abonnement.
        .task(id: "\(lecteur.mini)-\(lecteur.etat)-\(lecteur.enDiffere)") {
            // Le direct en pause s'enregistre : on lui laisse son heure et demie.
            let limite: Double? = switch lecteur.etat { case .pause: lecteur.enDiffere ? 5400 : 600; case .erreur: 120; default: nil }
            guard lecteur.mini, let limite else { return }
            try? await Task.sleep(for: .seconds(limite))
            if !Task.isCancelled { lecteur.arreter() }
        }
        .task(id: lecteur.mini && lecteur.etat == .fini) {
            guard lecteur.mini, lecteur.etat == .fini, let m = lecteur.media else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            if m.suivant != nil, magasin.enchainer { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion).suivant(m, reduit: true) } else { lecteur.arreter() }
        }
        .sensoryFeedback(.selection, trigger: navigation.onglet)
    }
}

/// Navigation d'un onglet, avec les destinations communes et la barre de diffusion en bas.
struct Pile<C: View>: View {
    /// L'onglet qui s'ouvre quand un widget demande une fiche.
    var accueil = false
    @ViewBuilder let contenu: C
    @State private var chemin: [Etape] = []
    @Namespace private var espace
    @Environment(Navigation.self) private var navigation

    var body: some View {
        NavigationStack(path: $chemin) {
            contenu
                .background { FondAura() }
                .safeAreaInset(edge: .bottom, spacing: 0) { BarreTele() }
                .navigationDestination(for: Etape.self) { e in
                    Group {
                        switch e {
                        case .fiche(let o, let d): FicheView(oeuvre: o).navigationTransition(.zoom(sourceID: d, in: espace))
                        case .rayon(let t, let id): GrilleView(type: t, rayon: id)
                        case .liste: MaListeView()
                        case .reglages: ReglagesView()
                        case .categories(let t): CategoriesView(type: t)
                        case .rangees: RangeesView()
                        case .personne(let p): PersonneView(personne: p)
                        case .service: ServiceView()
                        case .telechargements: TelechargementsView()
                        case .echange: EchangeView()
                        case .widgets: WidgetsView()
                        }
                    }
                    .background { FondAura() }
                    .safeAreaInset(edge: .bottom, spacing: 0) { BarreTele() }
                }
        }
        .environment(\.espaceZoom, espace)
        .onChange(of: navigation.demande, initial: true) { if accueil, let d = navigation.demande { chemin = [d]; navigation.demande = nil } }
    }
}
extension EnvironmentValues { @Entry var espaceZoom: Namespace.ID? = nil }

struct SourceZoom: ViewModifier {
    let id: String
    var rayon: CGFloat = 12
    @Environment(\.espaceZoom) private var espace
    func body(content: Content) -> some View {
        if let espace { content.matchedTransitionSource(id: id, in: espace) { $0.clipShape(.rect(cornerRadius: rayon)) } } else { content }
    }
}

/// Affiche qu'on touche pour ouvrir la fiche.
struct CarteOeuvre: View {
    let oeuvre: Oeuvre
    let rayon: String
    var largeur: CGFloat? = 122
    /// Année et note sous l'affiche, pour départager des titres proches.
    var legende = false
    @Environment(Magasin.self) private var magasin
    private var depuis: String { rayon + "/" + oeuvre.id }

    var body: some View {
        if legende {
            VStack(alignment: .leading, spacing: 5) {
                lien
                HStack(spacing: 4) {
                    if let a = oeuvre.annee { Text(String(a)) }
                    if let n = oeuvre.note { Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.yellow); Text(n.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_FR")))) }
                    Text(" ")
                }.font(.caption2.weight(.medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).padding(.leading, 3).accessibilityHidden(true)
            }
        } else { lien }
    }
    private var lien: some View {
        NavigationLink(value: Etape.fiche(oeuvre, depuis: depuis)) {
            Affiche(image: oeuvre.affiche, titre: oeuvre.titre, graine: oeuvre.graine, cote: (largeur ?? 122) * 1.5, ratio: 2 / 3)
                .aspectRatio(2 / 3, contentMode: .fit).frame(width: largeur)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous)).contour(13)
                .overlay(alignment: .topTrailing) {
                    if case .film(let f) = oeuvre, f.versions.contains(where: { $0.poids == 4 }) {
                        Text("4K").font(.system(size: 10, weight: .heavy)).padding(.horizontal, 5).padding(.vertical, 2).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4)).padding(6)
                    }
                }
                .overlay { Repere(oeuvre: oeuvre) }
        }
        .buttonStyle(Enfonce()).modifier(SourceZoom(id: depuis))
        .accessibilityLabel([oeuvre.titre, oeuvre.estSerie ? "série" : "film", oeuvre.annee.map(String.init)].compactMap { $0 }.joined(separator: ", ")).accessibilityValue(magasin.vus.contains(oeuvre.id) ? "Déjà vu" : magasin.entames[oeuvre.id] != nil ? "Commencé" : "").accessibilityIdentifier(oeuvre.id)
        .contextMenu { MenuListe(oeuvre: oeuvre) }
    }
}

struct RangeeOeuvres: View {
    let titre: String
    let oeuvres: [Oeuvre]
    var tout: Etape? = nil
    var largeur: CGFloat = 122
    var body: some View {
        if !oeuvres.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(titre).titreSection().lineLimit(1)
                    Spacer()
                    if let tout {
                        NavigationLink(value: tout) { Text("Tout voir").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.6)).frame(minHeight: 44) }
                    }
                }.padding(.horizontal, 18).frame(minHeight: 30)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) { ForEach(oeuvres) { CarteOeuvre(oeuvre: $0, rayon: titre, largeur: largeur) } }.padding(.horizontal, 18).scrollTargetLayout()
                }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
            }
        }
    }
}

/// Les dix titres du moment, numérotés.
struct RangeeTop: View {
    let oeuvres: [Oeuvre]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Top 10 de la semaine").titreSection().padding(.horizontal, 18)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 14) {
                    ForEach(Array(oeuvres.enumerated()), id: \.element.id) { i, o in
                        VStack(alignment: .leading, spacing: 6) {
                            CarteOeuvre(oeuvre: o, rayon: "top", largeur: 138)
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text("\(i + 1)").font(.system(size: 26, weight: .black, design: .rounded)).foregroundStyle(LinearGradient.aura)
                                Text(o.titre).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                            }.frame(width: 138, alignment: .leading)
                        }
                    }
                }.padding(.horizontal, 18).scrollTargetLayout()
            }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
        }
    }
}

struct GrilleView: View {
    let type: TypeContenu
    let rayon: String
    @Environment(Magasin.self) private var magasin
    @AppStorage private var tri: TriOeuvres
    @State private var filtre: FiltreOeuvres = []
    init(type: TypeContenu, rayon: String) { self.type = type; self.rayon = rayon; _tri = AppStorage(wrappedValue: .ajout, "tri." + type.rawValue) }
    var body: some View {
        let v = magasin.vitrine
        let nom = (type == .films ? v.films.first { $0.id == rayon }?.categorie : v.series.first { $0.id == rayon }?.categorie)?.nom ?? ""
        ScrollView { GrilleTriee(type: type, rayon: rayon, prefixe: "grille-", tri: tri, filtre: $filtre).padding(.bottom, 24) }
            .navigationTitle(nom).barrePleine()
            .toolbar { ToolbarItem(placement: .topBarTrailing) { MenuTri(type: type, tri: $tri, filtre: $filtre, barre: true) } }
    }
}
struct GrilleOeuvres: View {
    let oeuvres: [Oeuvre]
    let rayon: String
    var legende = false
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 106, maximum: 170), spacing: 9)], spacing: 9) {
            ForEach(oeuvres) { CarteOeuvre(oeuvre: $0, rayon: rayon, largeur: nil, legende: legende) }
        }
    }
}

struct MaListeView: View {
    @Environment(Magasin.self) private var magasin
    var body: some View {
        ScrollView {
            if magasin.oeuvresListe.isEmpty { Vide(icone: "plus.circle", titre: "Ta liste est vide", texte: "Touche « Ma liste » sur un film ou une série pour le retrouver ici.").padding(.top, 60) }
            else { GrilleOeuvres(oeuvres: magasin.oeuvresListe, rayon: "liste").padding(.horizontal, 14).padding(.bottom, 24) }
        }.navigationTitle("Ma liste").barrePleine()
    }
}
