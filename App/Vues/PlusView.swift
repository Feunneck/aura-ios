import SwiftUI
import UIKit

/// Où aller, demandé de l'extérieur : un widget, un lien.
@MainActor @Observable final class Navigation {
    var onglet = 0
    var demande: Etape?
    /// Bas de la place réservée au mini-lecteur, juste au-dessus de la barre d'onglets.
    var basMini: CGFloat = 0
    /// Clavier ouvert : la place mesurée serait au-dessus de lui.
    var clavier = false
}

// MARK: téléchargements

/// Rond qui dit où en est un téléchargement ; un appui le lance, le met en pause ou le relance.
struct BoutonTelecharger: View {
    let id: String
    let lancer: () -> Void
    var petit = false
    @Environment(Telechargements.self) private var telechargements
    @State private var demander = false
    var body: some View {
        let t = telechargements.trouver(id), c: CGFloat = petit ? 22 : 24
        Button { if let t { if t.etat == .fini { demander = true } else { telechargements.basculer(id) } } else { lancer() } } label: {
            ZStack {
                if let t, t.etat == .encours || t.etat == .pause || t.etat == .attente {
                    Circle().stroke(.white.opacity(0.25), lineWidth: 2.5)
                    Circle().trim(from: 0, to: t.avancement).stroke(Color.turquoise, style: .init(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                    Image(systemName: t.etat == .pause ? "arrow.down" : t.etat == .attente ? "clock" : "pause.fill").font(.system(size: 9, weight: .black))
                } else { Image(systemName: t == nil ? "arrow.down.to.line" : t?.etat == .fini ? "arrow.down.circle.fill" : "exclamationmark.arrow.circlepath").font(.system(size: petit ? 17 : 20, weight: .semibold)).foregroundStyle(t?.etat == .fini ? Color.turquoise : t == nil ? .white : .orange) }
            }.frame(width: c, height: c)
                .overlay(alignment: .bottom) { if !petit { Text(texte(t)).font(.caption).fixedSize().offset(y: 22) } }
                .padding(.bottom, petit ? 0 : 22).frame(maxWidth: petit ? 44 : .infinity, minHeight: petit ? 44 : 64).background { if !petit { Color.clear.surface(15, .white.opacity(0.07)) } }.contentShape(Rectangle())
        }
        .buttonStyle(Enfonce()).foregroundStyle(.white.opacity(0.9)).accessibilityLabel(texte(t)).accessibilityIdentifier("telecharger")
        .confirmationDialog("Déjà sur ton iPhone", isPresented: $demander, titleVisibility: .visible) { Button("Supprimer le téléchargement", role: .destructive) { telechargements.retirer(id) } }
    }
    private func texte(_ t: Telecharge?) -> String {
        switch t?.etat { case nil: "Télécharger"; case .attente: "En attente"; case .encours: telechargements.attendWifi ? "Attend le Wi-Fi" : "\(Int((t?.avancement ?? 0) * 100)) %"; case .pause: "En pause"; case .fini: "Téléchargé"; case .erreur: "Réessayer" }
    }
}

struct TelechargementsView: View {
    @Environment(Telechargements.self) private var telechargements
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    var body: some View {
        @Bindable var t = telechargements
        List {
            if t.liste.isEmpty { Vide(icone: "arrow.down.circle", titre: "Rien de téléchargé", texte: "Touche « Télécharger » sur un film ou un épisode pour le regarder sans connexion.").listRowBackground(Color.clear).listRowSeparator(.hidden) }
            else {
                Section { ForEach(t.liste) { ligne($0) }.onDelete { i in i.map { t.liste[$0].id }.forEach(t.retirer) } } footer: { Text((t.place > 0 ? "\(Self.taille(t.place)) sur cet iPhone. " : "") + "Fais glisser vers la gauche pour supprimer.") }.listRowBackground(Color.carte)
            }
            if t.liste.count(where: { $0.etat == .erreur }) > 1 { Button { t.toutRelancer() } label: { Label("Tout relancer", systemImage: "arrow.clockwise") }.listRowBackground(Color.carte) }
            if t.bloque, t.liste.contains(where: { $0.etat == .attente }) { Label("En attente : ton abonnement est utilisé par la lecture en cours.", systemImage: "hourglass").font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.carte) }
            if t.attendWifi, t.liste.contains(where: { $0.etat == .encours || $0.etat == .attente }) { Label("Tu es en données cellulaires : désactive « Wi-Fi seulement » pour télécharger maintenant.", systemImage: "antenna.radiowaves.left.and.right").font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.carte) }
            Section { Toggle("Wi-Fi seulement", isOn: $t.wifiSeul) } footer: { Text("Un seul téléchargement à la fois, en pause dès que tu regardes quelque chose par internet. Avant un voyage, rafraîchis Aura dans AltStore ou l'appli qui l'a installée : une appli expirée ne s'ouvre plus.") }.listRowBackground(Color.carte)
        }
        .scrollContentBackground(.hidden).navigationTitle("Téléchargements").barrePleine()
    }
    static func taille(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    private func ligne(_ x: Telecharge) -> some View {
        HStack(spacing: 13) {
            Button { lire(x) } label: {
                HStack(spacing: 13) {
                    Affiche(image: x.episode?.image ?? x.image, titre: "", graine: x.oeuvre?.graine ?? 1, cote: 90, titreVisible: false).frame(width: 58, height: 78).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(x.titre).font(.subheadline.weight(.bold)).lineLimit(2)
                        if !x.sousTitre.isEmpty { Text(x.sousTitre).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1) }
                        Text(etat(x)).font(.caption).foregroundStyle(x.etat == .erreur ? .orange : .white.opacity(0.6))
                        if x.etat != .fini, x.etat != .erreur { Barre(valeur: x.avancement, hauteur: 3) }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).allowsHitTesting(x.etat == .fini).accessibilityIdentifier("telechargement-\(x.id)")
            if x.etat == .fini { Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(LinearGradient.aura).accessibilityHidden(true) } else { BoutonTelecharger(id: x.id, lancer: {}, petit: true) }
        }.padding(.vertical, 3)
    }
    private func etat(_ x: Telecharge) -> String {
        switch x.etat {
        case .fini: Self.taille(x.total); case .encours: enCours(x); case .attente: "En attente"; case .pause: "En pause"; case .erreur: x.motif ?? "Interrompu"
        }
    }
    private func enCours(_ x: Telecharge) -> String {
        if telechargements.attendWifi { return "Attend le Wi-Fi" }
        if !Reseau.partage.enLigne { return "En attente du réseau" }
        let t = x.total > 0 ? "\(Self.taille(x.octets)) sur \(Self.taille(x.total))" : Self.taille(x.octets)
        return telechargements.vitesse.map { "\(t) · \(Self.taille(Int64($0)))/s" } ?? (x.octets > 0 ? "\(t) · en attente du serveur" : "Connexion au serveur…")
    }
    private func lire(_ x: Telecharge) {
        let j = Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion)
        if x.id.hasPrefix(Telecharge.ancien), let f = x.film, let v = x.version, let u = telechargements.local(x.id) { j.fichier(Media(id: x.id, titre: x.titre, sousTitre: x.sousTitre, image: x.image, contexte: .film(f, v), flux: Magasin.locaux(u))) }
        else if let f = x.film { j.film(f, x.version) }
        else if let s = x.serie, let e = x.episode {
            // La suite, ce sont les autres épisodes gardés sur l'iPhone, si le serveur n'est pas joignable.
            let l = telechargements.liste.compactMap { $0.serie?.id == s.id && $0.etat == .fini ? $0.episode : nil }.sorted { ($0.saison, $0.numero) < ($1.saison, $1.numero) }
            j.episode(s, e, magasin.detailsConnus(.serie(s))?.episodes ?? l)
        }
    }
}

// MARK: échange avec Aura TV

struct EchangeView: View {
    @Environment(Magasin.self) private var magasin
    @State private var reseau = EchangeReseau()
    @State private var code = ""
    @State private var adresse = ""
    @State private var choisi: EchangeReseau.Appareil?
    var body: some View {
        Form {
            Section {
                Label("Sur la TV, ouvre Aura TV › Réglages › « Envoyer vers un autre appareil ». Un code à 4 chiffres s'affiche.", systemImage: "1.circle.fill")
                if reseau.appareils.isEmpty { HStack(spacing: 12) { ProgressView(); Text("Recherche de la TV sur ce Wi-Fi…").foregroundStyle(.secondary) } }
                ForEach(reseau.appareils) { a in
                    Button { choisi = a } label: { HStack { Image(systemName: "tv"); Text(a.nom); Spacer(); if (choisi ?? reseau.appareils.first) == a { Image(systemName: "checkmark").foregroundStyle(Color.turquoise) } } }.foregroundStyle(.white)
                }
                if reseau.appareils.isEmpty { TextField("Ou son adresse : 192.168.1.20", text: $adresse).keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never) }
                TextField("Code à 4 chiffres", text: $code).keyboardType(.numberPad).font(.title3.monospacedDigit().weight(.bold)).onChange(of: code) { code = String(code.filter(\.isNumber).prefix(4)) }
                Button { if let e = (choisi ?? reseau.appareils.first)?.endroit ?? EchangeReseau.endroit(adresse) { Task { await reseau.recevoir(e, code: code, dans: magasin); code = "" } } } label: {
                    HStack { Text("Recevoir de la TV").fontWeight(.semibold); if reseau.etape == .reception { Spacer(); ProgressView() } }
                }.disabled(code.count != 4 || reseau.etape == .reception || (reseau.appareils.isEmpty && EchangeReseau.endroit(adresse) == nil))
            } header: { Text("Recevoir") } footer: { Text("Favoris, liste et reprises sont fusionnés : rien n'est perdu sur l'iPhone. Tes identifiants ne sont jamais échangés.") }.listRowBackground(Color.carte)
            if case .recu(let t) = reseau.etape { Section { Label(t, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }.listRowBackground(Color.carte) }
            if case .echec(let t) = reseau.etape { Section { Label(t, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }.listRowBackground(Color.carte) }
            Section {
                switch reseau.etape {
                case .envoi(let c, let a):
                    Label("Sur la TV : Réglages › « Recevoir d'un autre appareil », choisis « Aura iPhone », puis tape ce code.", systemImage: "2.circle.fill")
                    Text(c).font(.system(size: 46, weight: .black, design: .rounded).monospacedDigit()).kerning(8).frame(maxWidth: .infinity).foregroundStyle(LinearGradient.aura)
                    LabeledContent("Adresse, si la TV ne trouve pas l'iPhone", value: a).font(.footnote)
                case .envoye: Label("La TV a tout reçu. Les deux appareils sont à jour.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                default: Button("Renvoyer vers la TV") { Task { await reseau.envoyer(magasin) } }.disabled(reseau.recues == nil)
                }
            } header: { Text("Renvoyer") } footer: { Text(reseau.recues == nil ? "Reçois d'abord ceux de la TV : l'iPhone lui rendra ainsi ses propres réglages intacts, avec tes nouveautés." : "Garde cette page ouverte pendant l'envoi.") }.listRowBackground(Color.carte)
        }
        .scrollContentBackground(.hidden).navigationTitle("Aura TV").barrePleine()
        .onAppear { reseau.chercher() }.onDisappear { reseau.arreter() }
    }
}

// MARK: widgets

struct WidgetsView: View {
    @Environment(Magasin.self) private var magasin
    @State private var contenu = ContenuWidgets.exemple
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 9) {
                    pas("1", "Garde le doigt sur l'écran d'accueil de l'iPhone jusqu'à ce que les icônes tremblent.")
                    pas("2", "Touche « Modifier » en haut à gauche, puis « Ajouter un widget ».")
                    pas("3", "Cherche « Aura », choisis un widget et sa taille.")
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(Color.carte, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                if ContenuWidgets.dossier == nil { Label("L'installation n'a pas gardé les widgets. Réinstalle Aura dans AltStore et choisis « Keep App Extensions ».", systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange) }
                Text("Récemment ajoutés").titreSection()
                cadre(338, 158) { VueNouveautes(titre: "Films récemment ajoutés", cartes: contenu.films, taille: .moyen) }
                Text("Films, séries ou les deux : garde le doigt sur le widget, puis « Modifier le widget ».").font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 14) { cadre(158, 158) { VueNouveautes(titre: "", cartes: contenu.films, taille: .petit) }; cadre(158, 158) { VueReprendre(cartes: contenu.reprendre, taille: .petit) } }
                Text("Reprendre").titreSection()
                cadre(338, 158) { VueReprendre(cartes: contenu.reprendre, taille: .moyen) }
                Text("En direct").titreSection()
                cadre(338, 354) { VueDirect(chaines: contenu.chaines, taille: .grand, date: .now) }
                Text("« Reprendre » et « En direct » existent aussi pour l'écran verrouillé.").font(.footnote).foregroundStyle(.secondary)
            }.padding(18)
        }
        .navigationTitle("Widgets").barrePleine()
        .task { if let c = ContenuWidgets.lire(), !c.films.isEmpty, !magasin.demo { contenu = c } }
    }
    private func pas(_ n: String, _ t: String) -> some View { HStack(alignment: .firstTextBaseline, spacing: 11) { Text(n).font(.headline.weight(.black)).foregroundStyle(LinearGradient.aura); Text(t).font(.subheadline) } }
    private func cadre<V: View>(_ l: CGFloat, _ h: CGFloat, @ViewBuilder _ v: () -> V) -> some View {
        v().frame(width: l, height: h).background { FondWidget() }.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)).allowsHitTesting(false)
    }
}

// MARK: sous-titres

/// Le texte posé sur l'image ; relu dix fois par seconde, à part du reste du lecteur.
struct SousTitresPoses: View {
    @Environment(Lecteur.self) private var lecteur
    let bas: CGFloat, cotes: CGFloat
    var body: some View {
        // Une piste du fichier choisie dans le menu remplace celle-ci.
        if !lecteur.repliques.isEmpty, lecteur.texteChoisi == nil {
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                if let t = Srt.a(lecteur.instant - lecteur.decalage, lecteur.repliques) {
                    Text(t).font(.system(size: 19, weight: .semibold)).multilineTextAlignment(.center).foregroundStyle(.white).shadow(color: .black, radius: 1).shadow(color: .black, radius: 3)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 7)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.horizontal, cotes).padding(.bottom, bas)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct ChercherSousTitres: View {
    let media: Media
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(\.dismiss) private var fermer
    @State private var langue = "fr"
    @State private var liste: [SousTitres.Choix]?
    @State private var erreur: String?
    @State private var enCours: Int?
    var body: some View {
        NavigationStack {
            List {
                if !lecteur.repliques.isEmpty {
                    Section("Décalage") {
                        HStack {
                            Button { lecteur.decaler(-0.5) } label: { Image(systemName: "minus.circle.fill").font(.title2) }.accessibilityLabel("Plus tôt")
                            Spacer(); Text(lecteur.decalage == 0 ? "Aucun" : "\(lecteur.decalage > 0 ? "+" : "")\(lecteur.decalage.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_FR")))) s").monospacedDigit().fontWeight(.semibold); Spacer()
                            Button { lecteur.decaler(0.5) } label: { Image(systemName: "plus.circle.fill").font(.title2) }.accessibilityLabel("Plus tard")
                        }.buttonStyle(.borderless)
                        Button("Retirer ces sous-titres", role: .destructive) { lecteur.retirerSousTitres(); fermer() }
                    }.listRowBackground(Color.carte)
                }
                if magasin.openSubtitles == nil, !magasin.demo {
                    Vide(icone: "captions.bubble", titre: "Il manque ta clé", texte: "Crée une clé gratuite sur opensubtitles.com (rubrique API consumers), puis colle-la dans Réglages › Sous-titres en ligne.").listRowBackground(Color.clear)
                } else {
                    Picker("Langue", selection: $langue) { Text("Français").tag("fr"); Text("Anglais").tag("en") }.pickerStyle(.segmented).listRowBackground(Color.clear)
                    if let erreur { Label(erreur, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).listRowBackground(Color.carte) }
                    if let l = liste {
                        if l.isEmpty, erreur == nil { Text("Aucun sous-titre dans cette langue.").foregroundStyle(.secondary).listRowBackground(Color.carte) }
                        ForEach(l) { c in
                            Button { Task { await poser(c) } } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(c.nom).font(.subheadline.weight(.semibold)).lineLimit(2)
                                        Text(["\(c.telechargements.formatted(.number.locale(Locale(identifier: "fr_FR")))) téléchargements", c.sourds ? "malentendants" : nil, c.traduitParMachine ? "traduction automatique" : nil].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(); if enCours == c.id { ProgressView() }
                                }
                            }.foregroundStyle(.white).disabled(enCours != nil)
                        }.listRowBackground(Color.carte)
                    } else if erreur == nil { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                }
            }
            .scrollContentBackground(.hidden).background { FondAura() }.navigationTitle("Sous-titres").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { fermer() } } }
            .task(id: langue) { await chercher() }
        }.preferredColorScheme(.dark)
    }
    private func chercher() async {
        liste = nil; erreur = nil
        if magasin.demo { liste = [.init(id: 1, nom: "Démonstration.FR", langue: "fr", telechargements: 1240, sourds: false, traduitParMachine: false)]; return }
        guard let s = magasin.openSubtitles else { return }
        do {
            let l: [SousTitres.Choix]
            switch media.contexte {
            case .film(let f, _): l = try await s.chercher(titre: f.titre, annee: f.annee, tmdb: f.tmdb, episode: nil, langue: langue)
            case .episode(let x, let e, _): l = try await s.chercher(titre: x.titre, annee: nil, tmdb: x.tmdb, episode: (e.saison, e.numero), langue: langue)
            default: l = []
            }
            if !Task.isCancelled { liste = l }
        } catch { if !Task.isCancelled { erreur = error.localizedDescription } }
    }
    private func poser(_ c: SousTitres.Choix) async {
        enCours = c.id; erreur = nil; defer { enCours = nil }
        do {
            let d = magasin.demo ? Data("1\n00:00:01,000 --> 00:59:00,000\nLe vent se lève. Il faut partir.\n".utf8) : try await magasin.openSubtitles?.telecharger(c) ?? Data()
            if lecteur.poserSousTitres(d) { fermer() } else { erreur = "Ce fichier est illisible, essaie-en un autre." }
        } catch { erreur = error.localizedDescription }
    }
}

// MARK: infos de lecture

/// Ce qu'Aura a essayé pour lire ce contenu ; ni adresse ni identifiant, donc sans risque dans une capture.
struct InfosLecture: View {
    static func s(_ d: Double) -> String { d.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "fr_FR"))) + " s" }
    @Environment(Lecteur.self) private var lecteur
    @Environment(\.dismiss) private var fermer
    var body: some View {
        NavigationStack {
            List {
                Section(lecteur.media?.titre ?? "Lecture") {
                    LabeledContent("Lecteur", value: lecteur.flux.map { $0.moteur == .natif ? "Apple" : "VLC" } ?? "Aucun")
                    LabeledContent("Image", value: lecteur.moteur.map { $0.image ? ($0.definition.width > 0 ? "\(Int($0.definition.width)) × \(Int($0.definition.height))" : "Oui") : "Non" } ?? "Non")
                }.listRowBackground(Color.carte)
                Section("Vitesse") {
                    if let d = lecteur.delais.last { LabeledContent("Première image", value: Self.s(d)) }
                    if lecteur.delais.count > 1 { LabeledContent("Moyenne des \(lecteur.delais.count) dernières", value: Self.s(lecteur.delais.reduce(0, +) / Double(lecteur.delais.count))) }
                    if let o = Chrono.ouvert { LabeledContent("Ouverture de l'appli", value: Self.s(o)) }
                    if let c = Chrono.complet { LabeledContent("Listes complètes", value: Self.s(c)) }
                }.listRowBackground(Color.carte)
                Section { ForEach(Array(lecteur.journal.enumerated()), id: \.offset) { Text($0.element).font(.footnote.monospaced()) } } header: { Text("Essais") } footer: { Text("Si une chaîne reste noire, envoie une capture de cet écran : il ne contient ni adresse ni identifiant.") }.listRowBackground(Color.carte)
            }
            .scrollContentBackground(.hidden).background { FondAura() }.navigationTitle("Infos de lecture").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { fermer() } } }
        }.preferredColorScheme(.dark)
    }
}
