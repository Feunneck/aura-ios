import AVKit
import SwiftUI

struct LecteurView: View {
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    @State private var commandes = true
    @State private var touche = 0
    @State private var programmes: [Programme] = []
    @State private var saut: (Int, Int)?
    @State private var fiche: Poste?
    @State private var compte: Int?
    @State private var enchaine: Task<Void, Never>?
    @State private var chercheSousTitres = false
    @State private var details = false
    /// Liste rapide des chaînes, à droite de l'image en largeur.
    @State private var liste = false
    private static let fixe = ProcessInfo.processInfo.arguments.contains("-commandes")

    private var jouer: Jouer { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion) }
    private var media: Media? { lecteur.media }
    private var direct: Bool { media?.enDirect == true }
    /// Ce qui passe maintenant, puis la suite.
    private var suite: [Programme] { let t = Horloge.partage.t; return programmes.filter { $0.fin > t } }
    private var actuel: Programme? { let t = Horloge.partage.t; return suite.first { $0.debut <= t } }

    var body: some View {
        GeometryReader { g in
            let couche = g.size.width > g.size.height
            let panneau = !couche && media?.poste != nil
            VStack(spacing: 0) {
                video(couche: couche, panneau: panneau)
                    .frame(height: panneau ? g.size.width * 9 / 16 : nil)
                if panneau, let m = media, let p = m.poste { PanneauDirect(media: m, poste: p, programmes: suite) { fiche = p }.transition(.opacity) }
            }
            .frame(width: g.size.width, height: g.size.height)
            .onChange(of: couche) { liste = false }
        }
        .background { Color.black.ignoresSafeArea() }
        .statusBarHidden(!commandes).persistentSystemOverlays(commandes ? .automatic : .hidden)
        .onAppear { lecteur.agrandi(); Ecran.autoriser(.allButUpsideDown) }
        .task {
            // Un film s'ouvre en largeur, une fois l'écran du lecteur en place.
            guard !direct else { return }
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { Ecran.autoriser(.allButUpsideDown); Ecran.tourner(.landscapeRight) }
        }
        .onDisappear { lecteur.ecran = false; Ecran.autoriser(.portrait); Ecran.tourner(.portrait) }
        .task(id: media?.id) {
            commandes = true; compte = nil
        }
        .task(id: "\(media?.id ?? "")-\(Horloge.partage.tranche)") {
            guard let p = media?.poste else { programmes = []; return }
            programmes = magasin.programmesConnus(p)
            let l = await magasin.programmes(p)
            if !Task.isCancelled { programmes = l }
        }
        // L'écran verrouillé suit aussi le programme.
        .onChange(of: actuel?.titre) { if direct, var m = media, let t = actuel?.titre { m.sousTitre = t; lecteur.completer(m) } }
        .task(id: "\(touche)-\(media?.id ?? "")-\(lecteur.etat == .lecture)-\(liste)") {
            guard commandes, !liste, lecteur.etat == .lecture, !Self.fixe, !UIAccessibility.isVoiceOverRunning else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { withAnimation { commandes = false } }
        }
        .task(id: lecteur.etat == .fini) {
            guard lecteur.etat == .fini, media?.suivant != nil, magasin.enchainer else { if lecteur.etat == .fini { commandes = true }; return }
            let t = Task { for n in stride(from: 8, to: 0, by: -1) { compte = n; try? await Task.sleep(for: .seconds(1)); if Task.isCancelled { return } }; suivant() }
            enchaine = t
            await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
        }
        .sheet(item: $fiche) { ChaineView(poste: $0) }
        .sheet(isPresented: $details) { InfosLecture() }
        .sheet(isPresented: $chercheSousTitres) { if let m = media { ChercherSousTitres(media: m) } }
    }

    /// Le direct continue de s'enregistrer pendant la pause.
    private func pauseDirect(_ couche: Bool) -> some View {
        VStack(spacing: 7) {
            if !commandes { Image(systemName: "pause.circle").font(.system(size: 30, weight: .light)).foregroundStyle(LinearGradient.aura) }
            Text("Direct en pause").font(.headline)
            // Avec les commandes, la place manque sous le titre en hauteur.
            if !commandes || couche { Text(lecteur.duree == nil ? "Préparation…" : "La suite est gardée. Tu reprendras ici.").font(.footnote).foregroundStyle(.white.opacity(0.65)) }
        }.foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: commandes ? .top : .center).padding(.top, commandes ? (couche ? 70 : 14) : 0).background(Color.anthracite).allowsHitTesting(false).accessibilityElement(children: .combine).accessibilityIdentifier("direct-en-pause")
    }
    /// Passer le générique ou le résumé ; au générique de fin, l'épisode suivant.
    @ViewBuilder private var passer: some View {
        if let p = lecteur.passage, lecteur.etat != .fini, p.genre != .fin || media?.suivant != nil {
            Button { if p.genre == .fin { lecteur.finirMaintenant(); suivant() } else { lecteur.passer(p) } } label: {
                Label(p.genre.texte, systemImage: "forward.end.fill").font(.subheadline.weight(.bold)).padding(.horizontal, 18).frame(height: 46).modifier(FondBouton())
            }.buttonStyle(Enfonce()).accessibilityIdentifier("passer").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(.trailing, 20).transition(.opacity)
        }
    }

    // MARK: image et gestes

    private func video(couche: Bool, panneau: Bool) -> some View {
        ZStack {
            Color.black
            HoteVideo(vue: lecteur.ecran || lecteur.presente ? lecteur.moteur?.vue : nil).ignoresSafeArea(edges: panneau ? [] : .all).accessibilityIdentifier("video")
            if lecteur.sansImage {
                VStack(spacing: 8) { Image(systemName: "waveform").font(.system(size: 30, weight: .light)).foregroundStyle(LinearGradient.aura); Text("Son seulement").font(.headline); Text("Cette chaîne n'envoie pas d'image pour le moment.").font(.footnote).foregroundStyle(.white.opacity(0.65)) }
                    .foregroundStyle(.white).opacity(commandes ? 0.25 : 1).allowsHitTesting(false)
            }
            if lecteur.exterieur {
                VStack(spacing: 8) { Image(systemName: "airplay.video").font(.system(size: 34, weight: .light)).foregroundStyle(LinearGradient.aura); Text("Lecture sur AirPlay").font(.headline) }
                    .foregroundStyle(.white).opacity(commandes ? 0.25 : 1).allowsHitTesting(false)
            }
            if lecteur.pauseEnregistree { pauseDirect(couche) }
            // À côté du bouton « Passer le générique » quand l'écran est large, au-dessus sinon : jamais sous les commandes.
            SousTitresPoses(bas: (commandes ? (couche ? 96 : 74) : (couche ? 26 : 10)) + (lecteur.passage == nil || couche ? 0 : 58), cotes: couche && lecteur.passage != nil ? 210 : 40)
            HStack(spacing: 0) { zone(-10); zone(10) }.ignoresSafeArea()
            if let (sens, n) = saut {
                Label("\(n) s", systemImage: sens < 0 ? "gobackward" : "goforward").font(.title3.weight(.bold)).padding(16).background(.black.opacity(0.5), in: Capsule())
                    .frame(maxWidth: .infinity, alignment: sens < 0 ? .leading : .trailing).padding(.horizontal, 50).allowsHitTesting(false).transition(.opacity)
            }
            if case .erreur(let m) = lecteur.etat { messageErreur(m) }
            else if lecteur.etat == .attente {
                VStack(spacing: 12) {
                    HaloAttente()
                    if let i = lecteur.info { Text(i).font(.subheadline.weight(.semibold)).foregroundStyle(.white).shadow(radius: 4).accessibilityIdentifier("info") }
                }.allowsHitTesting(false)
            }
            if commandes { habillage(couche: couche, panneau: panneau).padding(.trailing, liste && couche ? 316 : 0).transition(.opacity) }
            if liste, couche, direct, let p = media?.poste {
                ListeRapide(poste: p, zapper: { jouer.poste($0) }) { withAnimation(.snappy) { liste = false } }.frame(width: 304).frame(maxWidth: .infinity, alignment: .trailing).padding(.vertical, 10).padding(.trailing, 8).transition(.move(edge: .trailing).combined(with: .opacity)).zIndex(3)
            }
            passer.padding(.bottom, commandes ? (couche ? 92 : 78) : 26)
            episodeSuivant
        }
        .clipped()
        .gesture(DragGesture(minimumDistance: 40).onEnded { g in
            let d = g.translation
            if abs(d.width) > abs(d.height) * 1.5 { if direct, !liste { zapper(d.width < 0 ? 1 : -1) } } else if d.height > 100 { quitter() }
        })
        .simultaneousGesture(MagnifyGesture().onEnded { g in withAnimation { lecteur.remplir = g.magnification > 1 } })
    }
    /// Un appui montre les commandes, deux avancent ou reculent de dix secondes.
    private func zone(_ s: Int) -> some View {
        Color.clear.contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard lecteur.duree != nil else { return }
                lecteur.sauter(Double(s))
                withAnimation { saut = (s, saut?.0 == s ? saut!.1 + 10 : 10) }
                let n = saut!.1
                Task { try? await Task.sleep(for: .seconds(0.8)); if saut?.1 == n { withAnimation { saut = nil } } }
            }
            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { if liste { liste = false } else { commandes.toggle() } }; touche += 1 }
    }

    // MARK: commandes

    private func habillage(couche: Bool, panneau: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                rond(magasin.miniLecteur ? "chevron.down" : "xmark", magasin.miniLecteur ? "Continuer en petit" : "Fermer") { quitter() }.accessibilityIdentifier("fermer")
                if !panneau, let m = media {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.titre).font(.headline).lineLimit(1)
                        Text(direct ? actuel?.titre ?? m.sousTitre : m.sousTitre).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }.padding(.leading, 4)
                }
                Spacer()
                BoutonDiffusion().frame(width: 40, height: 40).modifier(RondSombre())
                // VLC ne sait pas envoyer vers AirPlay : le bouton ne s'affiche que s'il sert.
                if lecteur.moteur is MoteurApple { RouteAirPlay().frame(width: 40, height: 40).modifier(RondSombre()).accessibilityLabel("AirPlay") }
                options
            }
            Spacer(minLength: 0)
            centre
            Spacer(minLength: 0)
            if couche { basLarge } else { basHaut(panneau) }
        }
        .padding(.horizontal, panneau ? 8 : 16).padding(.vertical, panneau ? 2 : 10).foregroundStyle(.white)
        .background { LinearGradient(colors: [.black.opacity(0.75), .black.opacity(0.15), .black.opacity(0.15), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false) }
    }
    /// En hauteur : la barre de temps, puis les boutons.
    @ViewBuilder private func basHaut(_ panneau: Bool) -> some View {
        let couche = false
        if lecteur.duree != nil { Defilement(couche: couche) { touche += 1 } }
        else if direct, !panneau, let p = actuel {
            HStack(spacing: 12) { Text(p.debut.heure); Barre(valeur: p.avancement(a: Horloge.partage.t)); Text(p.fin.heure) }.font(.footnote.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
        }
        HStack {
            if lecteur.enDiffere {
                Button { lecteur.revenirAuDirect() } label: { HStack(spacing: 6) { Circle().fill(.white.opacity(0.5)).frame(width: 7, height: 7); Text("Revenir au direct").font(.caption.weight(.heavy)) }.padding(.horizontal, 11).frame(height: 30).background(.white.opacity(0.18), in: Capsule()).frame(minHeight: 40) }.buttonStyle(.plain).accessibilityIdentifier("revenir")
            } else if direct { HStack(spacing: 6) { Circle().fill(Color.direct).frame(width: 7, height: 7); Text("EN DIRECT").font(.caption.weight(.heavy)) } }
            menuVersions
            Spacer()
            if !direct, media?.suivant != nil, lecteur.passage?.genre != .fin { Button { suivant() } label: { Label("Épisode suivant", systemImage: "forward.end.fill").font(.subheadline.weight(.semibold)).frame(minHeight: 44) }.buttonStyle(.plain) }
            rond(couche ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", couche ? "Réduire" : "Plein écran") { Ecran.tourner(couche ? .portrait : .landscapeRight) }
        }.frame(height: 40)
    }
    /// En largeur : tout tient sur une ligne, dans un panneau lisible sur n'importe quelle image.
    private var basLarge: some View {
        HStack(spacing: 13) {
            if lecteur.enDiffere { boutonDirect } else if direct { signeDirect }
            if direct, !liste || lecteur.duree == nil { menuVersions }
            if lecteur.duree != nil { Defilement(couche: true) { touche += 1 } }
            else if direct, let p = actuel {
                if !liste { Text(p.debut.heure).font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(.white.opacity(0.8)) }
                Barre(valeur: p.avancement(a: Horloge.partage.t))
                if !liste { Text(p.fin.heure).font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(.white.opacity(0.8)) }
            } else { Spacer(minLength: 0) }
            if !direct {
                menuVersions
                if media?.suivant != nil, lecteur.passage?.genre != .fin { simple("forward.end.fill", "Épisode suivant") { suivant() } }
            }
            if direct, !liste, let p = magasin.precedente(media?.poste) { simple("arrow.uturn.backward", "Revenir à \(p.nom)") { jouer.poste(p) }.accessibilityIdentifier("derniere-chaine") }
            simple("arrow.down.right.and.arrow.up.left", "Réduire") { Ecran.tourner(.portrait) }
            if direct { simple("list.bullet", "Liste des chaînes") { withAnimation(.snappy) { liste.toggle() } }.foregroundStyle(liste ? Color.turquoise : .white).accessibilityIdentifier("liste-chaines") }
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(height: 54)
        .background { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial).overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black.opacity(0.42)) } }.contour(18)
    }
    private var signeDirect: some View { HStack(spacing: 6) { Circle().fill(Color.direct).frame(width: 7, height: 7); Text("EN DIRECT").font(.caption.weight(.heavy)).fixedSize() } }
    private var boutonDirect: some View {
        Button { lecteur.revenirAuDirect() } label: { HStack(spacing: 6) { Circle().fill(.white.opacity(0.5)).frame(width: 7, height: 7); Text("Revenir au direct").font(.caption.weight(.heavy)).fixedSize() }.padding(.horizontal, 11).frame(height: 30).background(.white.opacity(0.18), in: Capsule()).frame(minHeight: 40) }.buttonStyle(.plain).accessibilityIdentifier("revenir")
    }
    private func simple(_ icone: String, _ nom: String, _ f: @escaping () -> Void) -> some View {
        Button { f(); touche += 1 } label: { Image(systemName: icone).font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(Enfonce()).accessibilityLabel(nom)
    }
    @ViewBuilder private var centre: some View {
        let pret = lecteur.enLecture || lecteur.etat == .fini, zappe = direct && !lecteur.enDiffere
        HStack(spacing: 42) {
            if zappe { rond("backward.end.fill", "Chaîne précédente", 48) { zapper(-1) } } else { rond("gobackward.10", "Reculer de 10 secondes", 52) { lecteur.sauter(-10) }.opacity(pret ? 1 : 0) }
            rond(lecteur.etat == .pause ? "play.fill" : lecteur.etat == .fini ? "arrow.counterclockwise" : "pause.fill", lecteur.etat == .lecture ? "Pause" : "Lecture", 64) { lecteur.pauseOuLecture() }.opacity(pret ? 1 : 0).disabled(!pret).accessibilityIdentifier("lecture-pause")
            if zappe { rond("forward.end.fill", "Chaîne suivante", 48) { zapper(1) } } else { rond("goforward.10", "Avancer de 10 secondes", 52) { lecteur.sauter(10) }.opacity(pret ? 1 : 0) }
        }
    }
    /// La qualité en cours, toujours visible : un appui propose les autres.
    @ViewBuilder private var menuVersions: some View {
        if let p = media?.poste, direct, p.variantes.count > 1 {
            Menu { ChoixQualite(poste: p) } label: { pilule((lecteur.auto ? "Auto · " : "") + (lecteur.flux?.qualite ?? "Qualité")) }.accessibilityIdentifier("qualite").accessibilityLabel("Qualité")
        } else if case .film(let f, let v) = media?.contexte, f.versions.count > 1 {
            Menu { ForEach(f.versions) { x in Button { jouer.changer(f, x) } label: { if x == v { Label(x.nom, systemImage: "checkmark") } else { Text(x.nom) } } } } label: { pilule(v.nom) }.accessibilityIdentifier("qualite").accessibilityLabel("Version")
        }
    }
    private func pilule(_ t: String) -> some View {
        HStack(spacing: 5) { Text(t).lineLimit(1); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)) }
            .font(.caption.weight(.heavy)).foregroundStyle(.white).padding(.horizontal, 11).frame(height: 30).background(.white.opacity(0.18), in: Capsule()).frame(minHeight: 40).contentShape(Rectangle())
    }
    private var options: some View {
        Menu {
            if lecteur.pistesAudio.count > 1 {
                Picker(selection: Binding(get: { lecteur.audioChoisi ?? -1 }, set: { lecteur.choisirAudio($0) })) { ForEach(lecteur.pistesAudio) { Text($0.nom).tag($0.id) } } label: { Label("Langue", systemImage: "waveform") }.pickerStyle(.menu)
            }
            if !lecteur.pistesTexte.isEmpty {
                Picker(selection: Binding(get: { lecteur.texteChoisi ?? -1 }, set: { lecteur.choisirTexte($0 < 0 ? nil : $0) })) { Text("Aucun").tag(-1); ForEach(lecteur.pistesTexte) { Text($0.nom).tag($0.id) } } label: { Label("Sous-titres", systemImage: "captions.bubble") }.pickerStyle(.menu)
            }
            if media?.retientPosition == true { Button(lecteur.repliques.isEmpty ? "Chercher des sous-titres" : "Sous-titres ajoutés", systemImage: "text.magnifyingglass") { chercheSousTitres = true } }
            if !direct {
                Picker(selection: Binding(get: { lecteur.rythme }, set: { lecteur.changerVitesse($0) })) { ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { Text($0 == 1 ? "Normale" : "\(Double($0).formatted(.number.locale(Locale(identifier: "fr_FR"))))×").tag($0) } } label: { Label("Vitesse", systemImage: "speedometer") }.pickerStyle(.menu)
            }
            Button(lecteur.remplir ? "Image entière" : "Remplir l'écran", systemImage: "arrow.up.left.and.arrow.down.right") { lecteur.remplir.toggle() }
            Menu("Minuterie", systemImage: "moon.zzz") {
                ForEach([15, 30, 60, 90], id: \.self) { n in Button("Arrêter dans \(n) min") { lecteur.programmerArret(n) } }
                if let f = lecteur.finMinuteur { Button("Annuler l'arrêt de \(f.heure)", role: .destructive) { lecteur.programmerArret(nil) } }
            }
            if let p = media?.poste, direct, p.archive > 0, let g = actuel, g.debutServeur != nil { Button("Depuis le début", systemImage: "backward.end") { jouer.rediffusion(p, g) } }
            if let p = media?.poste { Button("Programme de la chaîne", systemImage: "calendar") { fiche = p } }
            if lecteur.pip.possible { Button("Fenêtre flottante", systemImage: "pip.enter") { lecteur.pip.demarrer { lecteur.presente = false } } }
            Button("Infos de lecture", systemImage: "info.circle") { details = true }
            if magasin.miniLecteur { Button("Arrêter la lecture", systemImage: "stop.fill", role: .destructive) { lecteur.arreter() } }
        } label: { Image(systemName: "ellipsis").font(.system(size: 17, weight: .bold)).foregroundStyle(.white).frame(width: 40, height: 40).modifier(RondSombre()).frame(minWidth: 44, minHeight: 44) }
        .accessibilityLabel("Options")
    }
    private func annulerSuite() { enchaine?.cancel(); enchaine = nil; compte = nil; commandes = true; lecteur.suiteAnnulee = true }
    @ViewBuilder private var episodeSuivant: some View {
        if let n = media?.suivant, let compte, lecteur.etat == .fini {
            VStack(alignment: .leading, spacing: 10) {
                Text("Épisode suivant dans \(compte) s").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
                Text("\(n.code) · \(n.titre)").font(.headline).lineLimit(2)
                HStack { BoutonLecture(texte: "Lire") { suivant() }; Button("Annuler") { annulerSuite() }.font(.headline).foregroundStyle(.white).frame(minWidth: 90, minHeight: 50) }
            }.padding(16).frame(width: 320).background(Color.carte, in: RoundedRectangle(cornerRadius: 20)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(20)
        }
    }
    private func messageErreur(_ m: String) -> some View {
        VStack(spacing: 10) {
            Text(m).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
            Button("Réessayer") { lecteur.reessayer() }.buttonStyle(.borderedProminent).tint(.violet)
        }.padding(16).frame(maxWidth: 320).background(Color.carte.opacity(0.95), in: RoundedRectangle(cornerRadius: 18)).zIndex(2)
    }
    private func rond(_ icone: String, _ nom: String, _ t: CGFloat = 40, _ action: @escaping () -> Void) -> some View {
        Button { action(); touche += 1 } label: {
            Image(systemName: icone).font(.system(size: t * 0.42, weight: .semibold)).foregroundStyle(.white).frame(width: t, height: t).modifier(RondSombre(plein: icone == "pause.fill" || icone == "play.fill" || icone == "arrow.counterclockwise")).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).contentTransition(.symbolEffect(.replace))
        }.buttonStyle(Enfonce()).accessibilityLabel(nom)
    }

    // MARK: actions

    private func suivant() { if let m = media { jouer.suivant(m) } }
    private func zapper(_ pas: Int) {
        guard let p = media?.poste else { return }
        let l = PanneauDirect.liste(magasin, p)
        guard l.count > 1, let i = l.firstIndex(where: { $0.id == p.id }) else { return }
        jouer.poste(l[(i + pas + l.count) % l.count])
    }
    /// La lecture continue dans le mini-lecteur, sauf si elle est finie ou en panne.
    private func quitter() {
        if magasin.miniLecteur, lecteur.enLecture || lecteur.etat == .attente { lecteur.reduire() } else { lecteur.arreter() }
    }
}

/// Auto, puis chaque version de la chaîne. Le choix est retenu pour cette chaîne.
struct ChoixQualite: View {
    let poste: Poste
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    var body: some View {
        let l = poste.variantes.enumerated().sorted { ($1.element.poids, $0.offset) < ($0.element.poids, $1.offset) }.map(\.element)
        let cours = l.first { $0.id == lecteur.flux?.chaine }
        Button { magasin.choisir(nil, poste); lecteur.activerAuto() } label: {
            Text("Auto")
            if lecteur.auto { if let c = cours { Text("\(c.libelle) en ce moment") }; Image(systemName: "checkmark") }
        }
        ForEach(l) { x in
            Button { magasin.choisir(x, poste); lecteur.passer(a: x) } label: {
                Text(x.libelle)
                // Deux versions au même nom : le détail donné par le fournisseur les départage.
                if l.filter({ $0.libelle == x.libelle }).count > 1, x.etiquette != x.libelle { Text(x.etiquette) }
                if !lecteur.auto, x.id == cours?.id { Image(systemName: "checkmark") }
            }
        }
    }
}

/// Sous la vidéo tenue en hauteur : le programme, puis les autres chaînes pour zapper d'un doigt.
private struct PanneauDirect: View {
    let media: Media
    let poste: Poste
    let programmes: [Programme]
    let infos: () -> Void
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    @State private var autre: Poste?
    private var revu: Programme? { if case .rediffusion(_, let g) = media.contexte { g } else { nil } }

    static func liste(_ m: Magasin, _ p: Poste) -> [Poste] {
        if m.zapFavoris, m.estFavori(p), m.postesFavoris.count > 1 { return m.postesFavoris }
        if m.partiel { return m.postesFavoris }
        return m.vitrine.direct.first { p.categories.contains($0.id) }?.elements ?? m.postesFavoris
    }

    var body: some View {
        let t = Horloge.partage.t, p = revu ?? programmes.first { $0.debut <= t }, apres = programmes.first { $0.debut > t }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 13) {
                    LogoChaine(poste: poste, largeur: 72, hauteur: 50)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p?.titre ?? poste.nom).font(.title3.weight(.heavy)).lineLimit(2)
                        Text(p.map { "\(revu == nil ? poste.nom : "Rediffusion") · \($0.horaire)" } ?? "En direct").font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1).accessibilityIdentifier("titre-chaine")
                    }
                    Spacer(minLength: 0)
                    Button { magasin.basculerFavori(poste) } label: { Image(systemName: magasin.estFavori(poste) ? "heart.fill" : "heart").font(.title3).foregroundStyle(magasin.estFavori(poste) ? Color.direct : .white).frame(width: 44, height: 44) }.accessibilityLabel("Favori")
                }
                if let p {
                    if revu == nil { Barre(valeur: p.avancement(a: t)) }
                    if !p.resume.isEmpty { Text(p.resume).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(3) }
                }
                if revu != nil {
                    Button { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion).poste(poste) } label: {
                        Label("Revenir au direct", systemImage: "dot.radiowaves.left.and.right").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46).background(Color.direct.opacity(0.85), in: RoundedRectangle(cornerRadius: 13)).foregroundStyle(.white)
                    }.buttonStyle(Enfonce())
                }
                HStack(spacing: 10) {
                Button(action: infos) {
                    HStack { Image(systemName: "calendar"); Text(apres.map { "Ensuite : \($0.titre)" } ?? "Voir le programme").lineLimit(1); Spacer(); Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.4)) }
                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 46).surface(14).foregroundStyle(.white)
                }.buttonStyle(Enfonce())
                // La chaîne d'avant, à un appui : pour alterner entre deux matchs.
                if let d = magasin.precedente(poste) {
                    Button { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion).poste(d) } label: {
                        HStack(spacing: 9) { Image(systemName: "arrow.uturn.backward").font(.subheadline.weight(.bold)); LogoChaine(poste: d, largeur: 44, hauteur: 30) }.padding(.horizontal, 12).frame(minHeight: 46).surface(14).foregroundStyle(.white)
                    }.buttonStyle(Enfonce()).accessibilityLabel("Revenir à \(d.nom)").accessibilityIdentifier("derniere-chaine")
                }
                }
                Text("Autres chaînes").titreSection().padding(.top, 12)
                ForEach(Self.liste(magasin, poste).filter { $0.id != poste.id }) { p in LignePoste(poste: p) { autre = p } }
            }.padding(14)
        }
        .background(Color.anthracite).sheet(item: $autre) { ChaineView(poste: $0) }
    }
}

/// Fond d'un bouton posé sur l'image : lisible sur du blanc comme sur du noir.
struct RondSombre: ViewModifier {
    var plein = false
    func body(content: Content) -> some View {
        content.background { if plein { Circle().fill(LinearGradient.bouton).shadow(color: .violet.opacity(0.5), radius: 14) } else { Circle().fill(.black.opacity(0.45)) } }
            .overlay { Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1).allowsHitTesting(false) }
    }
}
/// Les chaînes du même rayon, sans quitter l'image.
private struct ListeRapide: View {
    let poste: Poste
    let zapper: (Poste) -> Void
    let fermer: () -> Void
    @Environment(Magasin.self) private var magasin
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("Chaînes").font(.headline); Spacer(); Button(action: fermer) { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white.opacity(0.75)).frame(width: 44, height: 44) }.accessibilityLabel("Fermer la liste") }.padding(.leading, 16)
            ScrollViewReader { d in
                ScrollView {
                    LazyVStack(spacing: 7) { ForEach(PanneauDirect.liste(magasin, poste)) { p in LigneRapide(poste: p, active: p.id == poste.id) { zapper(p) }.id(p.id) } }.padding(.horizontal, 10).padding(.bottom, 10)
                }.scrollIndicators(.hidden).onAppear { d.scrollTo(poste.id, anchor: .center) }
            }
        }
        .foregroundStyle(.white)
        .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.ultraThinMaterial).overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.anthracite.opacity(0.62)) } }.contour(22)
    }
}
private struct LigneRapide: View {
    let poste: Poste
    let active: Bool
    let action: () -> Void
    @Environment(Magasin.self) private var magasin
    @State private var programmes: [Programme] = []
    var body: some View {
        let t = Horloge.partage.t, p = programmes.first { $0.debut <= t && $0.fin > t }
        Button(action: action) {
            HStack(spacing: 11) {
                LogoChaine(poste: poste, largeur: 62, hauteur: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p?.titre ?? poste.nom).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(p == nil ? "En direct" : poste.nom).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    if let p { Barre(valeur: p.avancement(a: t), hauteur: 3).padding(.top, 2) }
                }
                Spacer(minLength: 0)
            }.padding(8).background(.white.opacity(active ? 0.13 : 0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { if active { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LinearGradient.aura, lineWidth: 1.5) } }.contentShape(Rectangle())
        }.buttonStyle(Enfonce()).accessibilityAddTraits(active ? .isSelected : [])
        .task(id: "\(poste.id)-\(Horloge.partage.tranche)") {
            programmes = magasin.programmesConnus(poste)
            if programmes.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }
            if !Task.isCancelled { programmes = await magasin.programmes(poste) }
        }
    }
}

/// Barre de temps qu'on fait glisser.
private struct Defilement: View {
    let couche: Bool
    let bouge: () -> Void
    @Environment(Lecteur.self) private var lecteur
    @State private var cible: Double?
    var body: some View {
        let d = lecteur.duree ?? 1, p = cible ?? lecteur.position
        let barre = Glissiere(valeur: p / d) { cible = $0 * d; bouge() } fin: { lecteur.allerA($0 * d); cible = nil; bouge() }
        Group {
            if couche { HStack(spacing: 11) { Text(Int(p).horloge); barre; Text("-" + Int(d - p).horloge) } }
            else { VStack(spacing: 4) { barre; HStack { Text(Int(p).horloge); Spacer(); Text("-" + Int(d - p).horloge) } } }
        }.font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(.white.opacity(0.85))
        .overlay(alignment: .top) { if cible != nil { Text(Int(p).horloge).font(.title2.monospacedDigit().weight(.heavy)).offset(y: -40) } }
        .accessibilityElement().accessibilityLabel("Position").accessibilityValue(Int(p).horloge)
        .accessibilityAdjustableAction { $0 == .increment ? lecteur.sauter(10) : lecteur.sauter(-10) }
    }
}
struct Glissiere: View {
    let valeur: Double
    let bouge: (Double) -> Void
    let fin: (Double) -> Void
    @GestureState private var tenue = false
    var body: some View {
        GeometryReader { g in
            let v = min(1, max(0, valeur)), l = max(1, g.size.width)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.28)).frame(height: tenue ? 8 : 5)
                Capsule().fill(LinearGradient.aura).frame(width: max(5, l * v), height: tenue ? 8 : 5)
                Circle().fill(.white).frame(width: tenue ? 22 : 15).offset(x: l * v - (tenue ? 11 : 7.5))
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle()).animation(.spring(duration: 0.25), value: tenue)
            .gesture(DragGesture(minimumDistance: 0).updating($tenue) { _, t, _ in t = true }
                .onChanged { bouge(min(1, max(0, $0.location.x / l))) }.onEnded { fin(min(1, max(0, $0.location.x / l))) })
        }.frame(height: 30)
    }
}

/// Accueille l'image du moteur en cours, qui peut changer pendant la lecture.
struct HoteVideo: UIViewRepresentable {
    let vue: UIView?
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.backgroundColor = .black; return v }
    func updateUIView(_ h: UIView, context: Context) {
        guard h.subviews.first !== vue else { return }
        h.subviews.forEach { $0.removeFromSuperview() }
        if let vue { vue.frame = h.bounds; vue.autoresizingMask = [.flexibleWidth, .flexibleHeight]; h.addSubview(vue) }
    }
}
struct RouteAirPlay: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView(); v.tintColor = .white; v.activeTintColor = UIColor(Color.turquoise); v.prioritizesVideoDevices = true; return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

@MainActor enum Ecran {
    private static var scene: UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
    static func autoriser(_ o: UIInterfaceOrientationMask) { Delegue.orientations = o; prevenir() }
    private static func prevenir() {
        for f in scene?.windows ?? [] {
            var v = f.rootViewController
            while let c = v { c.setNeedsUpdateOfSupportedInterfaceOrientations(); v = c.presentedViewController }
        }
    }
    static func fermerFeuilles() { scene?.windows.first(where: \.isKeyWindow)?.rootViewController?.dismiss(animated: false) }
    private static var demande: Task<Void, Never>?
    /// iOS refuse parfois la rotation pendant qu'un écran s'ouvre : on insiste un court instant.
    static func tourner(_ o: UIInterfaceOrientationMask) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        demande?.cancel()
        demande = Task {
            for _ in 0..<5 {
                guard !Task.isCancelled, let s = scene, s.effectiveGeometry.interfaceOrientation.isLandscape != (o != .portrait) else { return }
                prevenir()
                s.requestGeometryUpdate(.iOS(interfaceOrientations: o)) { _ in }
                try? await Task.sleep(for: .milliseconds(350))
            }
        }
    }
}
