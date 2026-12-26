import SwiftUI

/// Fiche d'un film ou d'une série.
struct FicheView: View {
    let oeuvre: Oeuvre
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    @Environment(Telechargements.self) private var telechargements
    @Environment(\.openURL) private var ouvrir
    @State private var details: Details?
    @State private var erreur = false
    @State private var saison: Int?
    @State private var toutLire = false
    @State private var teinte = Color.carte
    @State private var defile = false

    private var jouer: Jouer { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion) }
    private var d: Details { details ?? magasin.detailsConnus(oeuvre) ?? Details() }
    @State private var tmdb: Tmdb.Fiche?
    @State private var saga: [Oeuvre] = []
    @State private var proches: [Oeuvre] = []
    @State private var toute = false
    private var resume: String { if let t = tmdb?.resume, !t.isEmpty { t } else if !d.resume.isEmpty { d.resume } else if case .serie(let s) = oeuvre { s.resume } else { "" } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                entete
                actions.padding(.horizontal, 18)
                if !resume.isEmpty {
                    Text(resume).font(.body).foregroundStyle(.white.opacity(0.88)).lineLimit(toutLire ? nil : 4).lineSpacing(2).padding(.horizontal, 18)
                        .onTapGesture { withAnimation(.snappy) { toutLire.toggle() } }
                    if resume.count > 190 { Button(toutLire ? "Réduire" : "Lire la suite") { withAnimation(.snappy) { toutLire.toggle() } }.font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.65)).frame(minHeight: 32).padding(.horizontal, 18).padding(.top, -14) }
                }
                versions
                equipe
                if case .serie(let s) = oeuvre { episodes(s) }
                RangeeOeuvres(titre: tmdb?.nomSaga ?? "La saga", oeuvres: saga)
                RangeeOeuvres(titre: proches.count >= 4 ? "Tu aimeras aussi" : "Dans le même rayon", oeuvres: proches.count >= 4 ? proches : voisins).padding(.top, 6)
            }.padding(.bottom, 32)
        }
        .ignoresSafeArea(edges: .top).scrollIndicators(.hidden)
        .background { LinearGradient(colors: [teinte, .anthracite, .anthracite], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
        .navigationBarTitleDisplayMode(.inline)
        // Une fois le titre passé, la barre devient pleine : rien ne se lit plus derrière l'heure.
        .toolbarBackground(Color.anthracite, for: .navigationBar).toolbarBackground(defile ? .visible : .hidden, for: .navigationBar)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 330 } action: { _, x in withAnimation(.easeOut(duration: 0.2)) { defile = x } }
        .toolbar { ToolbarItem(placement: .principal) { Text(oeuvre.titre).font(.headline).lineLimit(1).opacity(defile ? 1 : 0).accessibilityHidden(!defile) } }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { BoutonDiffusion().frame(width: 36, height: 36) } }
        .task { await charger() }
        .task(id: Reseau.partage.enLigne) { await enrichir() }
        .accessibilityIdentifier("fiche")
    }
    private func enrichir() async {
        guard let t = magasin.tmdb, let r = oeuvre.tmdb, tmdb == nil, let f = await t.fiche(r) else { return }
        // Au lancement, seule la tranche de l'accueil est connue : on attend le catalogue entier.
        await magasin.attendreTout()
        let l = magasin.oeuvres(f.proches).filter { $0.id != oeuvre.id }
        withAnimation(.easeOut(duration: 0.3)) { tmdb = f; proches = Array(l.prefix(18)) }
        if let s = f.saga { saga = magasin.oeuvres(await t.saga(s)).filter { $0.id != oeuvre.id } }
    }
    /// Langue et qualité : un appui change la version, retenue pour la prochaine fois.
    @ViewBuilder private var versions: some View {
        let l = magasin.versions(oeuvre)
        if l.count > 1 {
            VStack(alignment: .leading, spacing: 6) {
                Text("Version").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 18)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(oeuvre.versions) { v in
                            Pastille(texte: v.nom, active: v.id == l[0].id) { magasin.choisir(v, oeuvre); if oeuvre.estSerie { details = nil }; Task { await charger() } }
                        }
                    }.padding(.horizontal, 18)
                }.scrollIndicators(.hidden)
            }
        }
    }
    private func charger() async {
        erreur = false
        magasin.visiter(oeuvre)
        do {
            let x = try await magasin.details(oeuvre)
            withAnimation(.easeOut(duration: 0.25)) { details = x }
            if saison == nil, case .serie(let s) = oeuvre { saison = magasin.derniere(serie: s)?.episode?.saison ?? x.saisons.first }
        } catch is CancellationError {} catch { erreur = true }
    }

    // MARK: haut de page

    private var entete: some View {
        let fond = tmdb?.fond ?? d.fond ?? { if case .serie(let s) = oeuvre { s.fond } else { nil } }()
        return Affiche(image: fond ?? oeuvre.affiche, titre: oeuvre.titre, graine: oeuvre.graine, cote: 620, titreVisible: false, couleur: $teinte)
            .frame(height: 430).frame(maxWidth: .infinity)
            .mask { LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.5), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    if let l = tmdb?.logo { LogoTitre(image: l, titre: oeuvre.titre) }
                    else { Text(oeuvre.titre).font(.system(size: 34, weight: .black, design: .rounded)).lineLimit(3).minimumScaleFactor(0.7).accessibilityIdentifier("titre-fiche").shadow(color: .black.opacity(0.4), radius: 8) }
                    HStack(spacing: 9) {
                        if let n = tmdb?.note ?? d.note ?? oeuvre.note { HStack(spacing: 3) { Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow); Text(n.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_FR")))) } }
                        if let a = d.annee ?? oeuvre.annee { Text(String(a)) }
                        if let t = d.duree { Text(t.dureeLisible) }
                        if oeuvre.estSerie, !d.saisons.isEmpty { Text(d.saisons.count == 1 ? "1 saison" : "\(d.saisons.count) saisons") }
                        if let e = tmdb?.etat, oeuvre.estSerie { Text(e) }
                        if let a = tmdb?.age { Etiquette(texte: a) }
                        if case .film(let f) = oeuvre, let q = f.qualite { Etiquette(texte: q) }
                    }.font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    if !genre.isEmpty { Text(genre).font(.subheadline).foregroundStyle(.white.opacity(0.65)).lineLimit(1) }
                }.padding(.horizontal, 18)
            }
    }
    private var genre: String { d.genre.replacingOccurrences(of: " / ", with: ", ") }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 16) {
            switch oeuvre {
            case .film(let f):
                let r = magasin.reprise(film: f)
                BoutonLecture(texte: r == nil ? (magasin.vus.contains(oeuvre.id) ? "Revoir" : "Lecture") : "Reprendre à \(Int(r!.position).horloge)") { jouer.film(f) }.accessibilityIdentifier("lecture")
                if let r { HStack(spacing: 10) { Barre(valeur: r.avancement); Text("Reste \(Int(r.duree - r.position).dureeLisible)").font(.caption).foregroundStyle(.secondary).fixedSize() } }
            case .serie(let s):
                if let (e, texte) = prochain(s) { BoutonLecture(texte: texte) { jouer.episode(s, e, d.episodes) }.accessibilityIdentifier("lecture") }
                else if erreur { Avertissement(texte: "Les épisodes n'ont pas pu être chargés.") { Task { await charger() } } }
                else if details == nil { ProgressView().frame(maxWidth: .infinity, minHeight: 50) }
                else { Text("Aucun épisode disponible.").foregroundStyle(.secondary) }
            }
            HStack(alignment: .top, spacing: 10) {
                rond(magasin.estDansListe(oeuvre) ? "checkmark" : "plus", "Ma liste") { magasin.basculerListe(oeuvre) }
                if case .film(let f) = oeuvre { BoutonTelecharger(id: telechargements.cle(f) ?? f.cleListe) { telechargements.ajouter(magasin.media(f)) } }
                if let u = bandeAnnonce { rond("play.rectangle", "Bande-annonce") { ouvrir(u) } }
                if case .film(let f) = oeuvre, magasin.reprise(film: f) != nil { rond("arrow.counterclockwise", "Du début") { jouer.film(f, debut: true) } }
                else if case .film(let f) = oeuvre { let vu = magasin.vus.contains(oeuvre.id); rond(vu ? "eye.fill" : "eye", vu ? "Déjà vu" : "Marquer vu") { magasin.marquerVu(f, !vu) }.accessibilityIdentifier("vu") }
            }
        }
    }
    private func rond(_ icone: String, _ nom: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) { Image(systemName: icone).font(.system(size: 20, weight: .semibold)).contentTransition(.symbolEffect(.replace)).frame(height: 24); Text(nom).font(.caption) }
                .foregroundStyle(.white.opacity(0.9)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: 64).surface(15, .white.opacity(0.07)).contentShape(Rectangle())
        }.buttonStyle(Enfonce())
    }
    private var bandeAnnonce: URL? {
        guard let b = d.bandeAnnonce else { return nil }
        return b.hasPrefix("http") ? URL(string: b) : URL(string: "https://www.youtube.com/watch?v=\(b)")
    }
    /// Reprendre l'épisode entamé, passer au suivant s'il est fini, sinon commencer la série.
    private func prochain(_ s: Serie) -> (Episode, String)? {
        let l = d.episodes
        guard let premier = l.first(where: { $0.saison > 0 }) ?? l.first else { return nil }
        guard let r = magasin.derniere(serie: s), let vu = r.episode, let i = l.firstIndex(where: { $0.id == vu.id }) else { return (premier, "Lecture \(premier.code)") }
        if !r.terminee { return (l[i], "Reprendre \(l[i].code)") }
        return i + 1 < l.count ? (l[i + 1], "Lecture \(l[i + 1].code)") : (premier, "Revoir \(premier.code)")
    }

    @ViewBuilder private var equipe: some View {
        if let gens = tmdb?.distribution, !gens.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Distribution").titreSection().padding(.horizontal, 18)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(gens) { p in
                            PortraitPersonne(personne: p)
                        }
                    }.padding(.horizontal, 18)
                }.scrollIndicators(.hidden)
            }
        }
        let distribution = tmdb?.distribution.isEmpty == false ? "" : d.distribution.isEmpty ? { if case .serie(let s) = oeuvre { s.distribution } else { "" } }() : d.distribution
        if !distribution.isEmpty || !d.realisation.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                if !distribution.isEmpty { Text("Avec ").foregroundStyle(.white.opacity(0.5)) + Text(distribution.split(separator: ",").prefix(5).joined(separator: ",")) }
                if !d.realisation.isEmpty { Text("De ").foregroundStyle(.white.opacity(0.5)) + Text(d.realisation) }
            }.font(.footnote).foregroundStyle(.white.opacity(0.8)).padding(.horizontal, 18)
        }
    }
    private var voisins: [Oeuvre] {
        let v = magasin.vitrine
        switch oeuvre {
        case .film(let f): return (v.films.first { f.categories.contains($0.id) }?.elements ?? []).lazy.filter { $0.id != f.id }.prefix(18).map(Oeuvre.film)
        case .serie(let s): return (v.series.first { s.categories.contains($0.id) }?.elements ?? []).lazy.filter { $0.id != s.id }.prefix(18).map(Oeuvre.serie)
        }
    }

    // MARK: épisodes

    @ViewBuilder private func episodes(_ s: Serie) -> some View {
        let saisons = d.saisons, n = saison ?? saisons.first ?? 1
        if !saisons.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Épisodes").titreSection()
                    Spacer()
                    let l = d.episodes.filter { $0.saison == n && !telechargements.cles.contains(s.cleEpisode($0.saison, $0.numero)) }
                    if !l.isEmpty {
                        Button { toute = true } label: { Label("Saison", systemImage: "arrow.down.to.line").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).frame(minHeight: 44) }.accessibilityLabel("Télécharger la saison").accessibilityIdentifier("saison-entiere")
                            .confirmationDialog("Télécharger \(l.count > 1 ? "les \(l.count) épisodes" : "l'épisode") de \(n == 0 ? "ces bonus" : "la saison \(n)") ?", isPresented: $toute, titleVisibility: .visible) { Button("Télécharger") { for e in l { telechargements.ajouter(magasin.media(s, e, d.episodes)) } } }
                    }
                }.padding(.horizontal, 18)
                if saisons.count > 1 {
                    RangeeFiltres(actif: n, marge: 18) { ForEach(saisons, id: \.self) { x in Pastille(texte: x == 0 ? "Bonus" : "Saison \(x)", active: x == n) { withAnimation(.snappy) { saison = x } }.id(x) } }
                }
            }
            LazyVStack(spacing: 16) { ForEach(d.episodes.filter { $0.saison == n }) { e in ligne(s, e) } }.padding(.horizontal, 18)
        }
    }
    private func ligne(_ s: Serie, _ e: Episode) -> some View {
        let r = magasin.reprise(s, e)
        return HStack(alignment: .top, spacing: 2) {
        Button { jouer.episode(s, e, d.episodes) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 13) {
                    Affiche(image: e.image ?? s.fond, titre: "", graine: e.id, cote: 150, titreVisible: false).frame(width: 134, height: 76)
                        .overlay { Image(systemName: r?.terminee == true ? "checkmark" : "play.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(width: 32, height: 32).background(.black.opacity(0.5), in: Circle()) }
                        .overlay(alignment: .bottom) { if let r, !r.terminee { Barre(valeur: r.avancement, hauteur: 3).padding(6) } }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(e.numero). \(e.titre)").font(.subheadline.weight(.bold)).lineLimit(2).multilineTextAlignment(.leading)
                        if let t = e.duree { Text(t.dureeLisible).font(.caption).foregroundStyle(.white.opacity(0.55)) }
                    }
                    Spacer(minLength: 0)
                }
                if !e.resume.isEmpty { Text(e.resume).font(.footnote).foregroundStyle(.white.opacity(0.62)).lineLimit(2).multilineTextAlignment(.leading) }
            }.foregroundStyle(.white).opacity(r?.terminee == true ? 0.6 : 1).contentShape(Rectangle())
        }
        .buttonStyle(Enfonce()).accessibilityIdentifier("episode-\(e.id)")
        .contextMenu {
            if !telechargements.cles.contains(s.cleEpisode(e.saison, e.numero)) { Button("Télécharger", systemImage: "arrow.down.to.line") { telechargements.ajouter(magasin.media(s, e, d.episodes)) } }
            Button(e.saison == 0 ? "Télécharger les bonus" : "Télécharger la saison \(e.saison)", systemImage: "arrow.down.circle") { for x in d.episodes where x.saison == e.saison { telechargements.ajouter(magasin.media(s, x, d.episodes)) } }
            Button(r?.terminee == true ? "Marquer comme non vu" : "Marquer comme vu", systemImage: "eye") { magasin.marquerVu([e], s, r?.terminee != true, parmi: d.episodes) }
            Button("Marquer vu jusqu'ici", systemImage: "eye.fill") { magasin.marquerVu(d.episodes.filter { $0.saison > 0 && ($0.saison, $0.numero) <= (e.saison, e.numero) }, s, true, parmi: d.episodes) }
            Button(e.saison == 0 ? "Marquer les bonus comme vus" : "Marquer la saison \(e.saison) comme vue", systemImage: "checkmark.rectangle.stack") { magasin.marquerVu(d.episodes.filter { $0.saison == e.saison }, s, true, parmi: d.episodes) }
        }
        BoutonTelecharger(id: s.cleEpisode(e.saison, e.numero), lancer: { telechargements.ajouter(magasin.media(s, e, d.episodes)) }, petit: true).padding(.top, 16)
        }
    }
}
/// Logo officiel du titre, à la place du texte.
private struct LogoTitre: View {
    let image: String
    let titre: String
    @State private var i: UIImage?
    var body: some View {
        Group { if let i { Image(uiImage: i).resizable().scaledToFit().frame(maxWidth: 250, maxHeight: 96, alignment: .bottomLeading) } else { Text(titre).font(.system(size: 34, weight: .black, design: .rounded)).lineLimit(3) } }
            .shadow(color: .black.opacity(0.5), radius: 8).accessibilityElement().accessibilityLabel(titre).accessibilityIdentifier("titre-fiche")
            .task { i = await Images.partage.charger(image, 760) }
    }
}

struct PortraitPersonne: View {
    let personne: Tmdb.Personne
    var body: some View {
        NavigationLink(value: Etape.personne(personne)) {
            VStack(spacing: 6) {
                Affiche(image: personne.photo, titre: "", graine: personne.id, cote: 92, titreVisible: false).frame(width: 82, height: 82).clipShape(Circle())
                Text(personne.nom).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.center)
                Text(personne.role).font(.caption2).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }.frame(width: 90).foregroundStyle(.white)
        }.buttonStyle(Enfonce())
    }
}
struct PersonneView: View {
    let personne: Tmdb.Personne
    @Environment(Magasin.self) private var magasin
    @State private var oeuvres: [Oeuvre]?
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Affiche(image: personne.photo, titre: "", graine: personne.id, cote: 180, titreVisible: false).frame(width: 150, height: 150).clipShape(Circle())
                Text(personne.nom).font(.system(size: 28, weight: .black, design: .rounded))
                if let l = oeuvres {
                    if l.isEmpty { Vide(icone: "film", titre: "Rien d'autre", texte: "Aucun autre titre dans ton abonnement.") }
                    else { GrilleOeuvres(oeuvres: l, rayon: "personne-\(personne.id)").padding(.horizontal, 14) }
                } else { ProgressView().padding(40) }
            }.padding(.vertical, 20)
        }
        .barrePleine()
        .task(id: Reseau.partage.enLigne) { await magasin.attendreTout(); if let t = magasin.tmdb { oeuvres = magasin.oeuvres(await t.filmographie(personne.id)) } else { oeuvres = [] } }
    }
}

extension Int {
    /// 3 725 secondes → « 1:02:05 ».
    var horloge: String {
        let s = Swift.max(0, self)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}
