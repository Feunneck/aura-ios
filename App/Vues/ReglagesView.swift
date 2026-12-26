import LocalAuthentication
import SwiftUI

struct ReglagesView: View {
    @Environment(Magasin.self) private var magasin
    @Environment(Rappels.self) private var rappels
    @State private var confirmer = false
    @State private var cle = ""
    @State private var cleSousTitres = ""
    @State private var essai = false
    @State private var message: String?
    @State private var sauvegarde: URL?
    @State private var importer = false
    @State private var complete = false
    private let fr = Locale(identifier: "fr_FR")

    var body: some View {
        @Bindable var magasin = magasin
        Form {
            if let d = magasin.infos?.expiration, d.timeIntervalSinceNow < 15 * 86400 {
                Section { Label("Ton abonnement \(d > .now ? "se termine" : "s'est terminé") le \(d.formatted(.dateTime.day().month(.wide).locale(fr))).", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }.listRowBackground(Color.carte)
            }
            Section {
                Picker(selection: $magasin.langue) { Text("Français").tag("vf"); Text("Version originale").tag("vo") } label: { Titre("Langue", "waveform") }
                Picker(selection: $magasin.sousTitres) { Text("Aucun").tag("non"); Text("Français").tag("fr"); Text("Ceux du film").tag("auto") } label: { Titre("Sous-titres", "captions.bubble") }
                Toggle(isOn: $magasin.autoQualite) { Titre("Qualité automatique du direct", "gauge.with.dots.needle.67percent") }
                Toggle(isOn: $magasin.miniLecteur) { Titre("Continuer en petit à la fermeture", "pip") }
                Toggle(isOn: $magasin.castDirect) { Titre("Chromecast sans l'iPhone", "tv.badge.wifi") }
                Toggle(isOn: $magasin.enchainer) { Titre("Enchaîner les épisodes", "forward.end") }
                Toggle(isOn: $magasin.sauterGeneriques) { Titre("Passer les génériques tout seul", "forward") }
                Toggle(isOn: $magasin.pauseDirect) { Titre("Mettre le direct en pause", "pause.circle") }
                Toggle(isOn: $magasin.zapFavoris) { Titre("Zapper entre mes favoris", "heart") }
                Picker(selection: $magasin.qualite) { Text("Équilibrée").tag("auto"); Text("La meilleure").tag("max"); Text("Économique").tag("eco") } label: { Titre("Qualité des chaînes", "sparkles.tv") }
            } header: { Text("Lecture") } footer: { Text("Équilibrée choisit la Full HD, puis la 4K en secours. En automatique, la qualité baisse si le réseau faiblit et remonte ensuite. Tu peux toujours la changer pendant la lecture.\n« Chromecast sans l'iPhone » : la télé ouvre elle-même l'adresse de ton serveur, avec tes identifiants. À réserver à un Wi-Fi de confiance. AirPlay fonctionne toujours ainsi.") }.listRowBackground(Color.carte)
            Section("Contenu et accueil") {
                NavigationLink(value: Etape.rangees) { Titre("Rangées de l'accueil", "rectangle.grid.1x2") }
                NavigationLink(value: Etape.telechargements) { Titre("Téléchargements", "arrow.down.circle") }
                NavigationLink(value: Etape.widgets) { Titre("Widgets de l'écran d'accueil", "square.grid.2x2") }
                NavigationLink(value: Etape.echange) { Titre("Échanger avec Aura TV", "arrow.left.arrow.right") }
            }.listRowBackground(Color.carte)
            Section {
                NavigationLink(value: Etape.categories(.direct)) { Titre("Chaînes", "tv") }
                NavigationLink(value: Etape.categories(.films)) { Titre("Films", "film") }
                NavigationLink(value: Etape.categories(.series)) { Titre("Séries", "rectangle.stack") }
                Toggle(isOn: Binding(get: { magasin.adulte }, set: { $0 ? deverrouiller() : magasin.montrerAdulte(false) })) { Titre("Afficher les catégories adultes", "eye") }
            } header: { Text("Catégories affichées") } footer: { Text("Masque les pays et les genres qui ne t'intéressent pas : l'accueil et la recherche n'en tiendront plus compte.") }.listRowBackground(Color.carte)
            if !magasin.demo {
                Section {
                    LabeledContent("Programmes jusqu'au", value: magasin.guideFin.flatMap { $0 > .now ? $0.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(fr)) : nil } ?? "Pas encore téléchargé")
                    if magasin.guideTravail {
                        HStack(spacing: 12) { ProgressView(); Text(magasin.guideEtape ?? "En cours…").monospacedDigit(); Spacer(); Button("Arrêter") { magasin.arreterGuide() }.buttonStyle(.borderless).foregroundStyle(Color.direct) }
                    } else { Button("Télécharger maintenant") { magasin.demanderGuide() } }
                    Toggle("Wi-Fi seulement", isOn: $magasin.guideWifi)
                    if let m = magasin.guideMessage { Text(m).font(.footnote).foregroundStyle(.orange) }
                } header: { Text("Guide TV complet") } footer: { Text("Plusieurs jours de programmes gardés sur l'iPhone, remplis une à deux fois par jour. « Télécharger maintenant » utilise aussi la 4G ou la 5G ; le fichier peut peser plus de 50 Mo et prendre plusieurs minutes. Garde Aura ouverte pendant ce temps.") }.listRowBackground(Color.carte)
            }
            if !rappels.liste.isEmpty {
                Section("Mes rappels") {
                    ForEach(rappels.liste) { r in
                        VStack(alignment: .leading, spacing: 2) { Text(r.titre).fontWeight(.semibold); Text((r.chaque ? "Chaque semaine · " : "") + (r.date?.formatted(.dateTime.weekday(.wide).day().month().locale(fr)) ?? "") + " · " + r.detail.replacingOccurrences(of: "Dans deux minutes sur ", with: "")).font(.caption).foregroundStyle(.secondary) }
                    }.onDelete { i in i.map { rappels.liste[$0].id }.forEach(rappels.retirer) }
                }.listRowBackground(Color.carte)
            }
            Section {
                if magasin.tmdb == nil {
                    SecureField("Clé d'API TMDB", text: $cle).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button { Task { essai = true; message = await Tmdb(cle: cle.trimmingCharacters(in: .whitespaces)).essayer(); essai = false; if message == nil { magasin.enregistrerTmdb(cle.trimmingCharacters(in: .whitespaces)); cle = "" } } } label: { HStack { Text("Activer"); if essai { Spacer(); ProgressView() } } }.disabled(cle.count < 20 || essai)
                } else { LabeledContent("TMDB", value: "Activé"); Button("Retirer la clé", role: .destructive) { magasin.enregistrerTmdb(nil) } }
                if let message { Text(message).font(.footnote).foregroundStyle(.orange) }
            } header: { Text("Fiches enrichies") } footer: { Text("Facultatif : logos, distribution avec photos, sagas et Top 10 de la semaine. La clé est gratuite sur themoviedb.org et reste dans le trousseau. Aura utilise l'API TMDB sans être approuvée ni certifiée par TMDB.") }.listRowBackground(Color.carte)
            Section {
                if magasin.openSubtitles == nil {
                    SecureField("Clé d'API OpenSubtitles", text: $cleSousTitres).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Activer") { magasin.enregistrerOpenSubtitles(cleSousTitres.trimmingCharacters(in: .whitespaces)); cleSousTitres = "" }.disabled(cleSousTitres.count < 16)
                } else { LabeledContent("OpenSubtitles", value: "Activé"); Button("Retirer la clé", role: .destructive) { magasin.enregistrerOpenSubtitles(nil) } }
            } header: { Text("Sous-titres en ligne") } footer: { Text("Facultatif : pendant un film ou un épisode, menu « … » puis « Chercher des sous-titres ». La clé est gratuite sur opensubtitles.com et reste dans le trousseau.") }.listRowBackground(Color.carte)
            Section {
                if !magasin.demo || ProcessInfo.processInfo.arguments.contains("-commandes") { Button("Sauvegarde complète avec mot de passe") { complete = true }.accessibilityIdentifier("sauvegarde-complete") }
                if let u = sauvegarde { ShareLink(item: u) { Text("Enregistrer la sauvegarde simple") } } else { Button("Sauvegarde simple, sans identifiants") { sauvegarde = magasin.exporter() } }
                Button("Restaurer une sauvegarde") { importer = true }
            } header: { Text("Sauvegarde") } footer: { Text("La complète contient le serveur, tes identifiants, tes clés, tes favoris, tes reprises et tes réglages. La simple n'a ni identifiants ni clés. Les téléchargements et l'affichage des catégories adultes n'y sont pas.") }.listRowBackground(Color.carte)
            Section("Abonnement et informations") {
                NavigationLink(value: Etape.service) { Titre("État du service", "waveform.path.ecg") }
                LabeledContent { Text(magasin.serveurAffiche) } label: { Titre("Serveur", "server.rack") }
                if let d = magasin.infos?.expiration { LabeledContent { Text(d.formatted(.dateTime.day().month(.wide).year().locale(fr))) } label: { Titre("Expire le", "calendar") } }
                if let m = magasin.infos?.connexionsMax { LabeledContent { Text("\(m)") } label: { Titre("Écrans en même temps", "rectangle.on.rectangle") } }
                LabeledContent { Text(magasin.vitrine.nbPostes.formatted(.number.locale(fr))) } label: { Titre("Chaînes", "tv") }
                LabeledContent { Text(magasin.vitrine.nbFilms.formatted(.number.locale(fr))) } label: { Titre("Films", "film") }
                LabeledContent { Text(magasin.vitrine.nbSeries.formatted(.number.locale(fr))) } label: { Titre("Séries", "rectangle.stack") }
                Button { Task { await magasin.actualiser() } } label: { HStack { Titre("Actualiser le catalogue", "arrow.clockwise"); Spacer(); if magasin.chargement { ProgressView() } } }.disabled(magasin.chargement)
            }.listRowBackground(Color.carte)
            Section {
                Button(magasin.demo ? "Quitter la démonstration" : "Se déconnecter", role: .destructive) { confirmer = true }
            } footer: { Text("Aura ne fournit aucun contenu : elle lit ceux de ton propre abonnement.\nVersion \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · lecteurs AVPlayer et VLC (VLCKit, licence LGPL 2.1) · génériques : TheIntroDB") }.listRowBackground(Color.carte)
        }
        .scrollContentBackground(.hidden).navigationTitle("Réglages").barrePleine()
        .task { await rappels.actualiser() }
        .restauration($importer).sheet(isPresented: $complete) { SauvegardeView() }
        .confirmationDialog(magasin.demo ? "Quitter la démonstration ?" : "Se déconnecter ?", isPresented: $confirmer, titleVisibility: .visible) {
            Button(magasin.demo ? "Quitter" : "Se déconnecter", role: .destructive) { withAnimation { magasin.deconnecter() } }
        } message: { if !magasin.demo { Text("Tes identifiants seront effacés de cet iPhone. Tes favoris et ta liste sont conservés.") } }
    }
    private func deverrouiller() {
        let c = LAContext()
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { magasin.montrerAdulte(true); return }
        Task { if (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Afficher les catégories adultes")) == true { magasin.montrerAdulte(true) } }
    }
}

/// Ligne de réglage avec son icône, toutes alignées.
private struct Titre: View {
    let texte: String, icone: String
    init(_ t: String, _ i: String) { texte = t; icone = i }
    var body: some View { Label { Text(texte) } icon: { Image(systemName: icone).foregroundStyle(LinearGradient(colors: [Color(red: 0.66, green: 0.54, blue: 1), .turquoise], startPoint: .topLeading, endPoint: .bottomTrailing)) } }
}

struct CategoriesView: View {
    let type: TypeContenu
    private var titre: String { switch type { case .direct: "Chaînes"; case .films: "Films"; case .series: "Séries" } }
    @Environment(Magasin.self) private var magasin
    @State private var recherche = ""
    var body: some View {
        let l = magasin.categories(type).filter { (magasin.adulte || !$0.estAdulte) && (recherche.isEmpty || $0.nom.correspond(a: recherche)) }
        List {
            Section {
                HStack {
                    Button(recherche.isEmpty ? "Tout afficher" : "Afficher ces résultats") { magasin.masquer(type, l, false) }
                    Spacer()
                    Button(recherche.isEmpty ? "Tout masquer" : "Masquer ces résultats") { magasin.masquer(type, l, true) }
                }.buttonStyle(.borderless)
            }.listRowBackground(Color.carte)
            Section { ForEach(l) { c in Toggle(c.nom, isOn: Binding(get: { !magasin.estMasquee(type, c) }, set: { magasin.masquer(type, [c], !$0) })) } }.listRowBackground(Color.carte)
        }
        .searchable(text: $recherche, placement: .navigationBarDrawer(displayMode: .always), prompt: "FR, sport, cinéma…").autocorrectionDisabled()
        .scrollContentBackground(.hidden).background { FondAura() }.navigationTitle(titre).barrePleine()
    }
}

struct RangeesView: View {
    @Environment(Magasin.self) private var magasin
    var body: some View {
        List {
            Section {
                ForEach(magasin.rangees) { r in
                    Toggle(r.genre.nom, isOn: Binding(get: { r.visible }, set: { v in magasin.ranger(magasin.rangees.map { $0.genre == r.genre ? Rangee(genre: r.genre, visible: v) : $0 }) }))
                }.onMove { de, vers in var l = magasin.rangees; l.move(fromOffsets: de, toOffset: vers); magasin.ranger(l) }
            } footer: { Text("Fais glisser pour changer l'ordre.") }.listRowBackground(Color.carte)
            Button("Rétablir l'ordre d'origine") { magasin.ranger(Rangee.lire(nil)) }.listRowBackground(Color.carte)
        }
        .environment(\.editMode, .constant(.active)).scrollContentBackground(.hidden).navigationTitle("Accueil").barrePleine()
    }
}

/// Internet, serveur, abonnement : dit d'où vient une panne.
struct ServiceView: View {
    @Environment(Magasin.self) private var magasin
    @State private var internet: Bool?
    @State private var serveur: String?
    @State private var bon: Bool?
    @State private var infos: InfosCompte?
    @State private var delai = 0
    var body: some View {
        Form {
            Section {
                ligne("Internet", internet, internet == false ? "Pas de connexion" : "Connecté")
                ligne("Serveur", bon, bon == true ? "Répond en \(delai) ms" : serveur ?? "")
                if let i = infos {
                    if let e = i.expiration { ligne("Abonnement", e > .now, (e > .now ? "Jusqu'au " : "Expiré le ") + e.formatted(.dateTime.day().month().year().locale(Locale(identifier: "fr_FR")))) }
                    if let a = i.connexionsActives, let m = i.connexionsMax { ligne("Écrans utilisés", a < max(m, 1), "\(a) sur \(m)") }
                }
            } footer: { if let i = infos, let a = i.connexionsActives, let m = i.connexionsMax, a >= m, m > 0 { Text("Tous tes écrans sont pris : arrête la lecture sur un autre appareil si une chaîne refuse de démarrer.") } }.listRowBackground(Color.carte)
            Button("Vérifier à nouveau") { Task { await verifier() } }.listRowBackground(Color.carte)
        }
        .scrollContentBackground(.hidden).navigationTitle("État du service").barrePleine().task { await verifier() }
    }
    private func ligne(_ n: String, _ ok: Bool?, _ t: String) -> some View {
        LabeledContent { HStack { if ok == nil { ProgressView() } else { Text(t).multilineTextAlignment(.trailing); Image(systemName: ok! ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(ok! ? .green : .orange) } } } label: { Text(n) }
    }
    private func verifier() async {
        internet = nil; bon = nil; infos = nil
        var r = URLRequest(url: URL(string: "https://www.apple.com/library/test/success.html")!, cachePolicy: .reloadIgnoringLocalCacheData); r.timeoutInterval = 8
        internet = (try? await URLSession.shared.data(for: r)) != nil
        let t = Date.now
        do { infos = try await magasin.source?.infos(); delai = Int(Date.now.timeIntervalSince(t) * 1000); bon = true } catch { serveur = error.localizedDescription; bon = false }
    }
}
