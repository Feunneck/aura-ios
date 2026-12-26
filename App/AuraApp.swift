import BackgroundTasks
import SwiftUI
import UserNotifications

final class Delegue: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Chaîne demandée en touchant un rappel.
    @MainActor static var ouvrirRappel: ((Int?, String?) -> Void)? { didSet { if let r = enAttente, let f = ouvrirRappel { enAttente = nil; f(r.0, r.1) } } }
    @MainActor private static var enAttente: (Int?, String?)?
    /// Seul le lecteur tourne ; le reste de l'appli reste en hauteur.
    static var orientations: UIInterfaceOrientationMask = .portrait
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        _ = Chrono.debut
        // Les versions précédentes pouvaient y laisser une clé.
        URLCache.shared.removeAllCachedResponses()
        Diffusion.preparer()
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func application(_ a: UIApplication, handleEventsForBackgroundURLSession id: String, completionHandler f: @escaping () -> Void) { Telechargements.finFond = f }
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler fini: @escaping (UNNotificationPresentationOptions) -> Void) { fini([.banner, .sound]) }
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler fini: @escaping () -> Void) {
        let u = r.notification.request.content.userInfo, p = u["poste"] as? Int, m = u["match"] as? String
        MainActor.assumeIsolated { if p != nil || m != nil { if let f = Self.ouvrirRappel { f(p, m) } else { Self.enAttente = (p, m) } } }
        fini()
    }
    func application(_ a: UIApplication, supportedInterfaceOrientationsFor w: UIWindow?) -> UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : Self.orientations
    }
}

@main
struct AuraApp: App {
    @UIApplicationDelegateAdaptor(Delegue.self) private var delegue
    @State private var magasin = Magasin()
    @State private var lecteur = Lecteur()
    @State private var diffusion = Diffusion()
    @State private var sport = SportMagasin()
    @State private var rappels = Rappels()
    @State private var telechargements = Telechargements()
    @State private var navigation = Navigation()
    @State private var widgets: AlimenterWidgets?
    @State private var lienEnAttente: URL?
    @State private var pret = false
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if !pret { FondAura().overlay { LogoAura(taille: 96) } }
                else if magasin.connecte { RacineView().transition(.opacity) }
                else { ConnexionView().transition(.opacity) }
            }
            .overlay { if magasin.restauration { ZStack { Color.black.opacity(0.45).ignoresSafeArea(); ProgressView("Restauration…").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)) } } }
            .alert(magasin.avis ?? "", isPresented: Binding(get: { magasin.avis != nil }, set: { if !$0 { magasin.avis = nil } })) { Button("OK") {} }
            .alert("Nouveau fournisseur ?", isPresented: Bindable(magasin).nouveauFournisseur) {
                Button("Repartir de zéro", role: .destructive) { Task { await magasin.repartirDeZero() } }
                Button("Tout garder", role: .cancel) {}
            } message: { Text("Tes favoris, ta liste et tes reprises viennent d'un autre serveur : ils risquent de désigner d'autres chaînes et d'autres films.") }
            .environment(magasin).environment(lecteur).environment(diffusion).environment(sport).environment(rappels).environment(telechargements).environment(navigation)
            .preferredColorScheme(.dark).tint(Color.turquoise)
            .environment(\.locale, Locale(identifier: "fr_FR"))
            .task {
                guard !pret else { return }
                // Réveillée en arrière-plan plus tôt : le chrono part de l'affichage.
                if Chrono.depuisLancement > 5 { Chrono.debut = ProcessInfo.processInfo.systemUptime }
                lecteur.noter = { magasin.noter($0, $1, $2) }
                diffusion.noter = { magasin.noter($0, $1, $2) }
                diffusion.brancher()
                Enregistreur.nettoyer()
                magasin.fichierLocal = { telechargements.local($0) }
                magasin.versionLocale = { telechargements.trouver($0)?.version?.id }
                magasin.autreFournisseur = { telechargements.archiver() }
                telechargements.adresse = { magasin.adresse($0) }
                lecteur.avantReseau = { let a = telechargements.bloquer(true), b = !diffusion.fichier && diffusion.lacher(); return a || b }
                diffusion.avantReseau = { telechargements.bloquer(true) }
                lecteur.diagnostiquer = { await magasin.occupation() }
                diffusion.diagnostiquer = { await magasin.occupation() }
                telechargements.diagnostiquer = { await magasin.occupation() }
                diffusion.langue = { (magasin.langue, magasin.sousTitres) }
                diffusion.enchaineVoulu = { magasin.enchainer }
                diffusion.enchainer = { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion).suivant($0) }
                lecteur.pauseVoulue = { magasin.pauseDirect }
                lecteur.sauterSeul = { magasin.sauterGeneriques }
                lecteur.chercherPassages = { m, d in
                    guard case .episode(let s, let e, _) = m.contexte else { return [] }
                    if magasin.demo { return [Passage(genre: .generique, debut: 3, fin: 90)] }
                    return await Passage.chercher(tmdb: s.tmdb, saison: e.saison, episode: e.numero, duree: d)
                }
                let w = AlimenterWidgets(magasin); widgets = w
                magasin.apresChangement = { w.prevoir() }
                magasin.occupe = { lecteur.media != nil || diffusion.connecte && diffusion.media != nil }
                lecteur.autoVoulue = { magasin.autoQualite }
                lecteur.langue = { (magasin.langue, magasin.sousTitres) }
                // On se connecte à la télé pendant une lecture : elle prend le relais au même endroit.
                diffusion.surConnexion = {
                    guard let m = lecteur.media else { return }
                    let p = lecteur.position
                    lecteur.arreter()
                    Task { try? await Task.sleep(for: .seconds(0.8)); diffusion.envoyer(m, a: m.enDirect ? 0 : p) }
                }
                await magasin.demarrer()
                Chrono.ouvert = Chrono.depuisLancement
                telechargements.relancer()
                withAnimation(.easeOut(duration: 0.3)) { pret = true }
                Delegue.ouvrirRappel = { id, match in
                    let jouer = Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion)
                    // Une fiche encore ouverte empêcherait le lecteur de s'afficher.
                    if !lecteur.presente { diffusion.telecommande = false; Ecran.fermerFeuilles() }
                    let avant = lecteur.media?.id
                    Task {
                        try? await Task.sleep(for: .milliseconds(300))
                        await magasin.attendreTout()
                        // Pour un match, la chaîne vérifiée par les programmes du jour, si elle arrive vite.
                        if let match {
                            Task { await sport.ouvrir(magasin) }
                            for _ in 0..<16 where sport.trouvees[match] == nil { try? await Task.sleep(for: .milliseconds(250)) }
                        }
                        guard lecteur.media?.id == avant else { return }
                        if let p = match.flatMap({ sport.trouvees[$0] }) ?? id.flatMap({ magasin.vitrine.posteParChaine[$0] }) { jouer.poste(p) }
                    }
                }
                if let u = lienEnAttente { lienEnAttente = nil; ouvrir(u) }
                await rappels.actualiser()
                #if targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("-tele"), let f = magasin.vitrine.filmsRecents.first { diffusion.simuler(magasin.media(f)) }
                if magasin.demo { telechargements.simuler(magasin.vitrine.filmsRecents.suffix(3).map { magasin.media($0) }) }
                #endif
                await magasin.attendreTout(); Chrono.complet = Chrono.depuisLancement
                await magasin.actualiserSiBesoin()
            }
            .onChange(of: phase) {
                if phase == .active, pret { Task { await magasin.actualiserSiBesoin() } }
                if phase != .inactive { telechargements.premierPlan(phase == .active) }
                if phase == .background { finir(); Self.programmer() }
            }
            .onChange(of: Reseau.partage.enLigne) {
                guard Reseau.partage.enLigne, pret else { return }
                telechargements.relancer()
                Task { if magasin.erreur != nil, !magasin.occupe() { await magasin.actualiser() } else { await magasin.actualiserSiBesoin() } }
            }
            .onChange(of: enLigne) { telechargements.bloquer(enLigne) }
            .onChange(of: magasin.connecte) { if !magasin.connecte { lecteur.arreter(); if diffusion.connecte { diffusion.deconnecter() }; telechargements.oublier(); widgets?.vider() } }
            .onOpenURL { u in if pret { ouvrir(u) } else { lienEnAttente = u } }
            .onChange(of: lecteur.media == nil) { if lecteur.media == nil, pret { Task { await magasin.actualiserSiBesoin() } } }
        }
        // iOS réveille l'appli de temps en temps : les nouveautés arrivent dans les widgets sans l'ouvrir.
        .backgroundTask(.appRefresh(Self.tacheFond)) {
            await Self.programmer()
            await rafraichir()
        }
    }
    static let tacheFond = "io.aura.lecteur.actualiser"
    @MainActor static func programmer() {
        let r = BGAppRefreshTaskRequest(identifier: tacheFond)
        r.earliestBeginDate = .now.addingTimeInterval(4 * 3600)
        try? BGTaskScheduler.shared.submit(r)
    }
    @MainActor private func rafraichir() async {
        if !magasin.connecte { await magasin.demarrer() }
        await magasin.actualiserSiBesoin()
        await (widgets ?? AlimenterWidgets(magasin)).alimenter()
    }
    /// Une vidéo passe par l'abonnement : ici, ou sur la télé.
    private var enLigne: Bool { (lecteur.media != nil && (lecteur.flux ?? lecteur.media?.flux.first)?.url.isFileURL != true) || ((diffusion.connecte && diffusion.media != nil || diffusion.enSursis) && !diffusion.fichier) }
    /// aura://fiche/film-123, aura://reprendre/serie-45, aura://chaine/678, aura://direct
    private func ouvrir(_ u: URL) {
        guard magasin.connecte, u.scheme == "aura" else { return }
        let id = u.lastPathComponent, n = id.split(separator: "-").last.flatMap { Int($0) } ?? 0
        let jouer = Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion)
        if !lecteur.presente { diffusion.telecommande = false; Ecran.fermerFeuilles() }
        let avant = lecteur.media?.id
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            await magasin.attendreTout()
            guard lecteur.media?.id == avant else { return }
            let o: Oeuvre? = id.hasPrefix("film") ? magasin.vitrine.filmParId[n].map(Oeuvre.film) : magasin.vitrine.serieParId[n].map(Oeuvre.serie)
            switch u.host() {
            case "chaine": if let p = magasin.vitrine.posteParChaine[n] { jouer.poste(p) }
            case "reprendre": if let x = magasin.enCours.first(where: { $0.oeuvre.id == id }) { jouer.reprendre(x) } else if let o { montrer(o) }
            case "fiche": if let o { montrer(o) }
            case "direct": navigation.onglet = 1
            default: navigation.onglet = 0
            }
        }
    }
    private func montrer(_ o: Oeuvre) { if lecteur.presente { lecteur.arreter() }; navigation.onglet = 0; navigation.demande = .fiche(o, depuis: "lien") }
    /// Laisse le temps d'écrire la dernière position avant qu'iOS n'endorme l'appli.
    private func finir() {
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        id = app.beginBackgroundTask { app.endBackgroundTask(id); id = .invalid }
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            await magasin.finirEcritures()
            if id != .invalid { app.endBackgroundTask(id); id = .invalid }
        }
    }
}

/// Lance une lecture au bon endroit : sur la télé si elle est connectée, sinon sur l'iPhone.
@MainActor struct Jouer {
    let magasin: Magasin, lecteur: Lecteur, diffusion: Diffusion
    func fichier(_ m: Media) { media(m) }
    private func media(_ m: Media, _ position: Double = 0, reduit: Bool = false, relancer: Bool = false) {
        // Déjà en cours en petit : on l'agrandit, sans couper la connexion ni revenir en arrière.
        if !diffusion.connecte, !relancer, !reduit, lecteur.mini, lecteur.media?.id == m.id, lecteur.enLecture || lecteur.etat == .attente { lecteur.presente = true; return }
        if diffusion.connecte { let lisait = lecteur.media != nil; lecteur.arreter(); diffusion.envoyer(m, a: position, apresLecture: lisait) } else { lecteur.ouvrir(m, a: position, reduit: reduit) }
    }
    /// Quelques secondes avant l'endroit quitté, pour se remettre dans la scène.
    private static func elan(_ p: Double?) -> Double { max(0, (p ?? 0) - 5) }
    func poste(_ p: Poste, variante: Int? = nil) { media(magasin.media(p, variante: variante), relancer: variante != nil); magasin.noterVue(p) }
    func rediffusion(_ p: Poste, _ g: Programme) { media(magasin.media(p, rediffusion: g)) }
    func film(_ f: Film, _ v: Version? = nil, debut: Bool = false) { media(magasin.media(f, v), debut ? 0 : Self.elan(magasin.reprise(film: f)?.position), relancer: debut || v != nil) }
    /// Même film, autre version, au même endroit.
    func changer(_ f: Film, _ v: Version) {
        magasin.choisir(v, .film(f))
        media(magasin.media(f, v), diffusion.connecte ? diffusion.position : lecteur.position, relancer: true)
    }
    func episode(_ s: Serie, _ e: Episode, _ tous: [Episode], debut: Bool = false, reduit: Bool = false) {
        let r = magasin.reprise(s, e)
        media(magasin.media(s, e, tous), debut || r?.terminee == true ? 0 : Self.elan(r?.position), reduit: reduit, relancer: debut)
    }
    /// Reprise depuis l'accueil : la lecture part tout de suite, la suite des épisodes arrive après.
    func reprendre(_ x: Magasin.EnCours) {
        switch x.oeuvre {
        case .film(let f): film(f)
        case .serie(let s):
            guard let e = x.episode else { return }
            if let l = magasin.detailsConnus(x.oeuvre)?.episodes, !l.isEmpty { episode(s, e, l); return }
            episode(s, e, [e])
            Task {
                guard let l = try? await magasin.details(x.oeuvre).episodes else { return }
                let m = magasin.media(s, e, l)
                lecteur.completer(m); diffusion.completer(m)
            }
        }
    }
    /// `reduit` : l'épisode s'enchaîne dans le mini-lecteur, sans reprendre tout l'écran.
    func suivant(_ m: Media, reduit: Bool = false) {
        if case .episode(let s, let e, let suite) = m.contexte, let n = suite.first { episode(s, n, [e] + suite, debut: true, reduit: reduit) }
    }
}
