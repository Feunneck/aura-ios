import CryptoKit
import Foundation
import Observation
import SwiftUI

@MainActor @Observable
final class Magasin {
    private(set) var source: (any Source)?
    private(set) var demo = false
    private(set) var infos: InfosCompte?
    private(set) var vitrine = Vitrine()
    private(set) var catalogue = Catalogue()
    private(set) var chargement = false
    /// Change à chaque déconnexion : une actualisation de l'ancien compte ne doit rien écrire dans le nouveau.
    @ObservationIgnored private var abonnement = 0
    var erreur: String?

    private(set) var favoris: [Int] = []
    private(set) var recents: [Int] = []
    private(set) var maListe: [String] = []
    private(set) var reprises: [String: Reprise] = [:]
    private(set) var masquees: Set<String> = []
    private(set) var adulte = false
    /// « auto », « max » (4K d'abord) ou « eco » (SD d'abord).
    var qualite = "auto" { didSet { reglages.set(qualite, forKey: "qualite") } }
    var autoQualite = true { didSet { reglages.set(autoQualite, forKey: "autoQualite") } }
    /// « vf » ou « vo » : choisit la version d'un titre et la piste audio.
    var langue = "vf" { didSet { reglages.set(langue, forKey: "langue") } }
    /// « non », « fr » ou « auto ».
    var sousTitres = "non" { didSet { reglages.set(sousTitres, forKey: "sousTitres") } }
    var enchainer = true { didSet { reglages.set(enchainer, forKey: "enchainer") } }
    var zapFavoris = false { didSet { reglages.set(zapFavoris, forKey: "zapFavoris") } }
    private(set) var rangees = Rangee.lire(nil)
    private(set) var recherches: [String] = []
    private(set) var tendances: [Oeuvre] = []
    private(set) var tmdb: Tmdb?
    /// Qualité choisie à la main, par chaîne (poids) ou par titre (identifiant de version).
    private var choix: [String: Int] = [:]
    private var visites: [String: Double] = [:]

    // Listes de l'accueil : calculées quand leurs sources changent, pas à chaque affichage.
    private(set) var postesFavoris: [Poste] = []
    private(set) var postesRecents: [Poste] = []
    private(set) var oeuvresListe: [Oeuvre] = []
    private(set) var enCours: [EnCours] = []
    private(set) var nouveauxEpisodes: [Serie] = []
    /// Films terminés et films entamés, pour les repères des affiches.
    private(set) var vus: Set<String> = []
    private(set) var entames: [String: Double] = [:]
    /// Ce que la dernière actualisation n'a pas pu lire (« les films »).
    private(set) var manques: [String] = []
    @ObservationIgnored var reseauCher: () -> Bool = { Reseau.partage.cher }
    /// Une vidéo joue : pas de gros téléchargement maintenant.
    @ObservationIgnored var occupe: () -> Bool = { false }
    /// Certains serveurs ne disent pas quelles chaînes ont un programme : on les interroge alors toutes.
    @ObservationIgnored private var guideConnu = false
    private func noterGuide() { guideConnu = catalogue.postes.contains { $0.variantes.contains { $0.guide } } }
    @ObservationIgnored private var ecriture: Task<Void, Never>?
    /// L'accueil est affiché, les listes complètes sont encore en lecture.
    private(set) var partiel = false
    @ObservationIgnored private var reste: Task<Void, Never>?
    /// À appeler avant tout ce qui a besoin des listes complètes.
    func attendreTout() async { await reste?.value }

    @ObservationIgnored private var guide: [Int: (Date, [Programme])] = [:]
    /// La grille de plusieurs jours, gardée sur l'iPhone.
    @ObservationIgnored let guideLocal: GuideLocal
    private(set) var guideDate: Date?
    private(set) var guideFin: Date?
    private(set) var guideTravail = false
    @ObservationIgnored private var guideEssai = Date.distantPast
    /// « Téléchargement : 12 Mo ».
    private(set) var guideEtape: String?
    @ObservationIgnored private var guideTour = 0
    @ObservationIgnored private var guideTache: Task<Void, Never>?
    private(set) var guideMessage: String?
    /// Le fichier pèse souvent des dizaines de mégaoctets : en Wi-Fi seulement, sauf demande.
    var guideWifi = true { didSet { reglages.set(guideWifi, forKey: "guideWifi") } }
    /// Mettre le direct en pause et le reprendre où on l'a laissé.
    /// Laisse le Chromecast ouvrir lui-même l'adresse du serveur : les identifiants passent alors sur le réseau local.
    var castDirect = false { didSet { reglages.set(castDirect, forKey: "castDirect") } }
    var miniLecteur = true { didSet { reglages.set(miniLecteur, forKey: "miniLecteur") } }
    var pauseDirect = true { didSet { reglages.set(pauseDirect, forKey: "pauseDirect") } }
    /// Passer les génériques sans rien toucher.
    var sauterGeneriques = false { didSet { reglages.set(sauterGeneriques, forKey: "sauterGeneriques") } }
    private(set) var openSubtitles: SousTitres?
    /// Fichier déjà téléchargé pour ce titre.
    @ObservationIgnored var fichierLocal: (String) -> URL? = { _ in nil }
    @ObservationIgnored var versionLocale: (String) -> Int? = { _ in nil }
    /// Appelé quand ce que montrent les widgets a changé.
    @ObservationIgnored var apresChangement: () -> Void = {}
    @ObservationIgnored private var fiches: [String: Details] = [:]
    @ObservationIgnored private let reglages: UserDefaults
    @ObservationIgnored private var preparation = 0

    init(reglages: UserDefaults = .standard, guide: URL = URL.applicationSupportDirectory.appending(path: "Guide")) {
        self.reglages = reglages
        guideLocal = GuideLocal(dossier: guide)
        chargerReglages()
    }

    private func chargerReglages() {
        func vrai(_ k: String, _ d: Bool) -> Bool { reglages.object(forKey: k) as? Bool ?? d }
        qualite = reglages.string(forKey: "qualite") ?? "auto"; langue = reglages.string(forKey: "langue") ?? "vf"; sousTitres = reglages.string(forKey: "sousTitres") ?? "non"
        autoQualite = vrai("autoQualite", true); enchainer = vrai("enchainer", true); zapFavoris = vrai("zapFavoris", false); guideWifi = vrai("guideWifi", true); pauseDirect = vrai("pauseDirect", true); miniLecteur = vrai("miniLecteur", true); castDirect = vrai("castDirect", false); sauterGeneriques = vrai("sauterGeneriques", false)
        openSubtitles = Coffre.secret("opensubtitles").map(SousTitres.init)
        lireEtatGuide()
        rangees = Rangee.lire(reglages.string(forKey: "rangees")); recherches = reglages.stringArray(forKey: "recherches") ?? []
        tmdb = Coffre.secret("tmdb").map(Tmdb.init)
    }

    var connecte: Bool { source != nil }
    var serveurAffiche: String { demo ? "Démonstration" : (source as? SourceXtream)?.compte.serveur.host ?? "" }

    // MARK: compte

    func demarrer() async {
        if ProcessInfo.processInfo.arguments.contains("-demo") { await ouvrirDemo(); return }
        guard let compte = Coffre.lire() else { return }
        if reglages.stringArray(forKey: "empreinte") == nil { reglages.set(Self.empreinte(compte), forKey: "empreinte") }
        if reglages.bool(forKey: "fournisseurADire") { nouveauFournisseur = true }
        await ouvrirCache(SourceXtream(compte: compte))
    }
    /// L'accueil d'abord, avec ce qu'il montrait la dernière fois ; le reste arrive derrière.
    func ouvrirCache(_ s: any Source) async {
        let m = Set(reglages.stringArray(forKey: "masquees") ?? []), a = reglages.bool(forKey: "adulte")
        let v = await Task.detached(priority: .userInitiated) { () -> Vitrine? in
            guard FileManager.default.fileExists(atPath: Self.fichier("direct").path), let c = Self.decoder("accueil"), !c.postes.isEmpty || !c.films.isEmpty else { return nil }
            return Vitrine.preparer(c, masquees: m, adulte: a)
        }.value
        guard let v else { await lireCache(); brancher(s, demo: false); return }
        vitrine = v; partiel = true
        brancher(s, demo: false)
        reste = Task { await lireCache(); if !Task.isCancelled { partiel = false; refaire() } }
    }
    /// Six heures en Wi-Fi, une journée en 4G ou 5G : les listes complètes pèsent lourd. Une liste incomplète, elle, n'attend pas.
    var delaiCatalogue: Double { reseauCher() && !reglages.bool(forKey: cle("incomplet")) ? 24 * 3600 : 6 * 3600 }
    /// Au lancement, le cache suffit s'il est récent : l'accueil s'affiche sans attendre.
    func actualiserSiBesoin() async {
        await attendreTout()
        guard !demo, connecte, !occupe() else { return }
        await Reseau.partage.attendre()
        if Date.now.timeIntervalSince(catalogue.date) > delaiCatalogue { await actualiser() }
        else if tendances.isEmpty { await chargerTendances() }
        if infos == nil || compteEnPanne || (infos?.expiration?.timeIntervalSinceNow ?? .infinity) < 7 * 86400 { await relireCompte() }
        await actualiserGuide()
    }
    @ObservationIgnored private var compteEnPanne = false
    /// Un abonnement terminé doit se voir dès l'accueil, même quand les listes viennent du cache.
    private func relireCompte() async {
        guard let source else { return }
        let compte = abonnement
        do {
            let i = try await source.infos()
            guard compte == abonnement else { return }
            infos = i; if compteEnPanne { compteEnPanne = false; erreur = nil }
        } catch let e as ErreurAura {
            switch e { case .compteInactif, .identifiants: if compte == abonnement { compteEnPanne = true; erreur = e.localizedDescription }; default: break }
        } catch {}
    }
    func connecter(_ compte: Compte) async throws {
        installer(compte, try await SourceXtream(compte: compte).infos())
        await actualiser()
    }
    /// Le serveur a dit oui : à partir d'ici, plus rien ne peut échouer.
    private func installer(_ compte: Compte, _ i: InfosCompte, demander: Bool = true) {
        let avant = reglages.stringArray(forKey: "empreinte") ?? [], neuf = Self.empreinte(compte)
        // Même serveur ou même nom : un renouvellement. Les deux changent : un autre fournisseur, donc d'autres numéros.
        let autre = avant.count == 2 && avant[0] != neuf[0] && avant[1] != neuf[1]
        if autre { autreFournisseur() }
        if autre, demander, ["favoris", "liste"].contains(where: { reglages.array(forKey: $0)?.isEmpty == false }) || (reglages.data(forKey: "reprises")?.count ?? 0) > 2 { nouveauFournisseur = true }
        reglages.set(neuf, forKey: "empreinte")
        Coffre.ranger(compte)
        effacerCache()
        infos = i
        brancher(SourceXtream(compte: compte), demo: false)
    }
    /// Rien de lisible : seulement de quoi reconnaître un changement.
    static func empreinte(_ c: Compte) -> [String] { [c.serveur.host ?? "", c.utilisateur].map { SHA256.hash(data: Data($0.lowercased().utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() } }
    /// Gardé jusqu'à la réponse, même si l'appli est fermée entre-temps.
    var nouveauFournisseur = false { didSet { reglages.set(nouveauFournisseur, forKey: "fournisseurADire") } }
    @ObservationIgnored var autreFournisseur: () -> Void = {}
    func repartirDeZero() async {
        await ecriture?.value
        // Sans la mémoire de l'échange, la TV n'y voit pas des retraits faits ici.
        for k in Self.clesCompte + ["echange"] { reglages.removeObject(forKey: k) }
        relire()
    }
    /// Vit ici et non dans l'écran : restaurer un compte remplace l'écran qui l'a demandé.
    private(set) var restauration = false
    var avis: String?
    func restaurerPuisDire(_ x: Data, _ mot: String, sansCompte: Bool = false) async -> Bilan {
        restauration = true
        let b = await restaurer(x, mot, sansCompte: sansCompte)
        restauration = false
        if b == .bon {
            avis = sansCompte ? "Favoris, reprises, clés et réglages sont restaurés." : "Ta sauvegarde est restaurée."
            if catalogue.postes.isEmpty, connecte { await actualiser() }
        }
        if b == .illisible { avis = "Ce fichier n'est pas une sauvegarde d'Aura." }
        return b
    }
    /// Pourquoi rien ne démarre. `sur` : le fournisseur l'affirme (compte expiré, refusé) ; sinon, un écran pris peut n'être que le nôtre qui se ferme.
    func occupation() async -> (texte: String, sur: Bool)? {
        guard !demo, let source else { return nil }
        do { return Self.occupation(try await source.infos()).map { ($0, false) } }
        catch let e as ErreurAura { if case .compteInactif = e { return (e.localizedDescription, true) }; return e == .identifiants ? (e.localizedDescription, true) : nil }
        catch { return nil }
    }
    nonisolated static func occupation(_ i: InfosCompte) -> String? {
        guard let a = i.connexionsActives, let m = i.connexionsMax, m > 0, a >= m else { return nil }
        return "Ton abonnement semble déjà utilisé ailleurs (\(a) écran\(a > 1 ? "s" : "") sur \(m)). Arrête la lecture sur l'autre appareil, puis réessaie."
    }
    func ouvrirDemo() async { brancher(SourceDemo(), demo: true); await actualiser() }
    func deconnecter() {
        if !demo {
            // L'historique est conservé, sans les vignettes qui portent l'adresse du serveur.
            let k = cle("reprises"), avant = ecriture
            nonisolated(unsafe) let u = reglages
            ecriture = Task.detached(priority: .utility) { await avant?.value; if let d = u.data(forKey: k) { let x = Self.sansImages(d); if !x.isEmpty { u.set(x, forKey: k) } } }
        }
        abonnement += 1; chargement = false
        reste?.cancel(); reste = nil; partiel = false
        if !demo { Coffre.vider(); effacerCache(); Images.partage.vider() }
        source = nil; demo = false; manques = []; infos = nil; catalogue = Catalogue(); vitrine = Vitrine(); guide = [:]; fiches = [:]; erreur = nil
        favoris = []; recents = []; maListe = []; reprises = [:]; masquees = []; adulte = false; refaire()
    }

    func actualiser() async {
        await attendreTout()
        guard let source, !chargement else { return }
        chargement = true; erreur = nil
        let compte = abonnement
        defer { if compte == abonnement { chargement = false } }
        async let direct = Self.essai { () -> ([Categorie], [Poste]) in
            async let c = source.categories(.direct)
            async let l = source.chaines()
            let (brutes, chaines) = try await (c, l), f = Regroupement.fusionner(brutes)
            return (f.categories, Poste.regrouper(chaines, categories: Dictionary(brutes.map { ($0.id, $0.nom) }, uniquingKeysWith: { a, _ in a }), vers: f.vers))
        }
        async let films = Self.essai { () -> ([Categorie], [Film]) in let c = try await source.categories(.films); return (c, try await source.films(c)) }
        async let series = Self.essai { () -> ([Categorie], [Serie]) in let c = try await source.categories(.series); return (c, try await source.series(c)) }
        var premiere: Error?, trous: [String] = [], rates = 0
        let avant = catalogue
        // Une réponse vide ne remplace jamais une liste connue : c'est une panne du serveur, pas un abonnement vidé.
        let direct_ = await direct
        guard compte == abonnement else { return }
        switch direct_ {
        case .success(let (c, l)) where !l.isEmpty || avant.postes.isEmpty: catalogue.categoriesDirect = c; catalogue.postes = l
        case .success: rates += 1; trous.append("les chaînes")
        case .failure(let e): rates += 1; trous.append("les chaînes"); premiere = e
        }
        if avant.postes.isEmpty { await preparer() }
        let films_ = await films, series_ = await series
        guard compte == abonnement else { return }
        switch films_ { case .success(let (c, l)) where !l.isEmpty || avant.films.isEmpty: catalogue.categoriesFilms = c; catalogue.films = l; default: rates += 1; if !avant.films.isEmpty { trous.append("les films") } }
        switch series_ { case .success(let (c, l)) where !l.isEmpty || avant.series.isEmpty: catalogue.categoriesSeries = c; catalogue.series = l; default: rates += 1; if !avant.series.isEmpty { trous.append("les séries") } }
        noterGuide()
        await preparer()
        guard compte == abonnement else { return }
        // Certains abonnements n'ont que le direct : l'absence de films n'est pas une panne.
        if let e = premiere, !(e is CancellationError) { erreur = e.localizedDescription }
        manques = trous
        if rates < 3 {
            // S'il manque quelque chose, on réessaie dans une demi-heure plutôt que dans six.
            reglages.set(!trous.isEmpty, forKey: cle("incomplet"))
            catalogue.date = trous.isEmpty ? .now : .now.addingTimeInterval(-5.5 * 3600)
            if !demo { ecrireCache(); await garderAccueil() }
        }
        if let i = try? await source.infos(), compte == abonnement { infos = i }
        await chargerTendances()
    }
    private nonisolated static func essai<T: Sendable>(_ f: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await f()) } catch { return .failure(error) }
    }
    private func preparer() async {
        await attendreTout()
        preparation += 1
        let n = preparation, c = catalogue, m = masquees, a = adulte
        let v = await Task.detached(priority: .userInitiated) { Vitrine.preparer(c, masquees: m, adulte: a) }.value
        if n == preparation, source != nil { vitrine = v; vitrine.numero = n; refaire() }
    }

    private func brancher(_ s: any Source, demo: Bool) {
        self.demo = demo; guide = [:]; fiches = [:]
        favoris = reglages.array(forKey: cle("favoris")) as? [Int] ?? (demo ? [9001, 9009, 9014] : [])
        recents = reglages.array(forKey: cle("recents")) as? [Int] ?? []
        maListe = reglages.stringArray(forKey: cle("liste")) ?? (demo ? ["film-105", "serie-504", "film-102"] : [])
        reprises = reglages.data(forKey: cle("reprises")).flatMap { try? JSONDecoder().decode([String: Reprise].self, from: $0) }?.filter(\.value.plausible) ?? [:]
        masquees = Set(reglages.stringArray(forKey: cle("masquees")) ?? [])
        adulte = reglages.bool(forKey: cle("adulte"))
        choix = reglages.dictionary(forKey: cle("choix")) as? [String: Int] ?? [:]
        visites = reglages.dictionary(forKey: cle("visites")) as? [String: Double] ?? [:]
        source = s
        refaire()
    }
    private func cle(_ nom: String) -> String { demo ? "demo.\(nom)" : nom }

    // MARK: catégories affichées

    func categories(_ t: TypeContenu) -> [Categorie] {
        switch t { case .direct: catalogue.categoriesDirect; case .films: catalogue.categoriesFilms; case .series: catalogue.categoriesSeries }
    }
    func estMasquee(_ t: TypeContenu, _ c: Categorie) -> Bool { masquees.contains(Vitrine.cle(t.rawValue, c.id)) }
    func masquer(_ t: TypeContenu, _ l: [Categorie], _ oui: Bool) {
        let k = l.map { Vitrine.cle(t.rawValue, $0.id) }
        if oui { masquees.formUnion(k) } else { masquees.subtract(k) }
        reglages.set(Array(masquees), forKey: cle("masquees"))
        Task { await preparer() }
    }
    func montrerAdulte(_ oui: Bool) { adulte = oui; reglages.set(oui, forKey: cle("adulte")); Task { await preparer() } }

    // MARK: chaînes

    func unique(_ ids: [Int]) -> [Poste] {
        var vus = Set<Int>()
        return ids.compactMap { vitrine.posteParChaine[$0] }.filter { vus.insert($0.id).inserted }
    }
    private func refaire() {
        func poser<T: Equatable>(_ k: ReferenceWritableKeyPath<Magasin, T>, _ v: T) { if self[keyPath: k] != v { self[keyPath: k] = v } }
        poser(\.postesFavoris, unique(favoris)); poser(\.postesRecents, unique(recents)); poser(\.oeuvresListe, lireListe())
        poser(\.enCours, lireEnCours()); poser(\.nouveauxEpisodes, lireNouveaux())
        var finis = Set<String>(), debuts: [String: Double] = [:]
        for r in reprises.values {
            guard let i = r.film, let f = vitrine.filmParId[i] else { continue }
            // Au vingtième près : une carte ne se redessine pas toutes les dix secondes.
            if r.terminee { finis.insert(f.cleListe) } else { debuts[f.cleListe] = max(0.05, (r.avancement * 20).rounded() / 20) }
        }
        poser(\.vus, finis); poser(\.entames, debuts)
        apresChangement()
    }
    func estFavori(_ p: Poste) -> Bool { p.variantes.contains { favoris.contains($0.id) } }
    func basculerFavori(_ p: Poste) {
        let ids = Set(p.variantes.map(\.id))
        if favoris.contains(where: ids.contains) { favoris.removeAll(where: ids.contains) } else { favoris.append(p.id) }
        reglages.set(favoris, forKey: cle("favoris")); refaire()
    }
    func deplacerFavoris(_ de: IndexSet, _ vers: Int) {
        // La liste affichée peut ignorer des favoris disparus du fournisseur : on repart de ce qui est visible.
        var visibles = postesFavoris.map(\.id)
        let caches = favoris.filter { vitrine.posteParChaine[$0] == nil }
        visibles.move(fromOffsets: de, toOffset: vers)
        favoris = visibles + caches
        reglages.set(favoris, forKey: cle("favoris")); refaire()
    }
    func noterVue(_ p: Poste) {
        let ids = Set(p.variantes.map(\.id))
        recents = Array(([p.id] + recents.filter { !ids.contains($0) }).prefix(16))
        reglages.set(recents, forKey: cle("recents")); refaire()
    }

    /// La dernière chaîne regardée avant celle-ci.
    func precedente(_ p: Poste?) -> Poste? { p.flatMap { p in postesRecents.first { $0.id != p.id } } }

    func programmes(_ p: Poste) async -> [Programme] {
        let c = p.pourGuide
        // Le serveur dit quelles chaînes ont un programme : inutile de l'interroger pour les autres.
        guard c.guide || !guideConnu, let source else { return [] }
        let connus = programmesConnus(p)
        if let l = await programmesLocaux(p, de: .now, a: .now.addingTimeInterval(36 * 3600)), l.count > 1 { guide[c.id] = (.now, l); return l }
        if let (lu, l) = guide[c.id] {
            let age = Date.now.timeIntervalSince(lu)
            if age < 7200, connus.count >= 3 || age < 600 || l.isEmpty && age < 1800 { return connus }
        }
        // Sans réponse, on garde ce qu'on savait et on redemandera : une panne n'est pas « pas de programme ».
        guard let l = await source.programmes(c, complet: false) else { return connus }
        guide[c.id] = (.now, l)
        return l.filter { $0.fin > .now }
    }
    /// Déjà connus, sans attendre : évite un clignotement quand on fait défiler.
    func programmesConnus(_ p: Poste) -> [Programme] { guide[p.pourGuide.id]?.1.filter { $0.fin > .now } ?? [] }
    func grille(_ p: Poste) async -> [Programme] {
        guard let source else { return [] }
        let jour = Calendar.current.startOfDay(for: .now), suite = await programmesLocaux(p, de: jour, a: jour.addingTimeInterval(8 * 86400)) ?? []
        // Seul le serveur sait ce qui est rejouable ; pour le reste, la grille gardée sur l'iPhone suffit.
        if p.archive == 0, suite.count > 8 { return suite }
        let l = await source.programmes(p.pourGuide, complet: true) ?? []
        let fin = l.last?.fin ?? .distantPast, tout = l + suite.filter { $0.debut >= fin }
        return tout.isEmpty ? await programmes(p) : tout
    }

    // MARK: guide complet

    private func lireEtatGuide() { let e = guideLocal.etat; guideDate = e?.date; guideFin = e?.fin }
    /// nil : pas de guide local pour cette chaîne, ou il ne suffit pas.
    func programmesLocaux(_ p: Poste, de: Date, a: Date) async -> [Programme]? {
        guard !demo, let fin = guideFin, fin > de, let e = p.epg, p.archive == 0 || infos?.fuseau != nil else { return nil }
        let g = guideLocal, jours = p.archive, fuseau = infos?.fuseau
        let l = await Task.detached(priority: .userInitiated) { () -> [Programme] in
            g.programmes(e, de: de, a: a).map { x in
                guard jours > 0, let fuseau else { return x }
                var y = x; y.debutServeur = Lecture.heureServeur(x.debut, fuseau); y.rejouable = x.fin <= .now && x.debut > .now.addingTimeInterval(-Double(jours) * 86400)
                return y
            }
        }.value
        return l.isEmpty ? nil : l
    }
    /// Pour la grille : une période précise, sinon ce que le serveur donne pour les prochaines heures.
    func programmes(_ p: Poste, de: Date, a: Date) async -> [Programme] {
        if let l = await programmesLocaux(p, de: de, a: a) { return l }
        return await programmes(p).filter { $0.fin > de && $0.debut < a }
    }
    struct Emission: Identifiable, Hashable { let poste: Poste; let programme: Programme; var id: String { "\(poste.id)-\(programme.debut.timeIntervalSince1970)" } }
    func chercherEmissions(_ t: String) async -> [Emission] {
        await attendreTout()
        if demo {
            guard t.pourIndex.count >= 3 else { return [] }
            var r: [Emission] = []
            for p in vitrine.tousPostes { for g in await programmes(p) where (" " + g.titre.pourIndex).contains(" " + t.pourIndex) { r.append(Emission(poste: p, programme: g)) } }
            return Array(r.sorted { $0.programme.debut < $1.programme.debut }.prefix(30))
        }
        guard guideFin != nil else { return [] }
        let g = guideLocal
        let l = await Task.detached(priority: .userInitiated) { g.chercher(t, de: .now) }.value
        var vus = Set<String>()
        return l.compactMap { x in vitrine.posteParEpg[x.canal].map { Emission(poste: $0, programme: x.programme) } }.filter { vus.insert($0.id).inserted }
            .enumerated().sorted { ($0.element.poste.francais ? 0 : 1, $0.offset) < ($1.element.poste.francais ? 0 : 1, $1.offset) }.map(\.element)
    }
    /// Le bouton des réglages : lance, ou remplace une tentative automatique déjà en route.
    func demanderGuide() { guideTache?.cancel(); guideTache = Task { await actualiserGuide(force: true) } }
    func arreterGuide() { guideTache?.cancel(); guideTache = nil; guideTour += 1; guideTravail = false; guideEtape = nil; guideMessage = nil }
    func actualiserGuide(force: Bool = false) async {
        await attendreTout()
        guard !demo, force || !guideTravail && !occupe(), let source, let u = source.grilleComplete() else { return }
        if !force, let d = guideDate, let f = guideFin, Date.now.timeIntervalSince(d) < 14 * 3600, f > .now.addingTimeInterval(20 * 3600) { return }
        if !force, Date.now.timeIntervalSince(guideEssai) < 6 * 3600 { return }
        guideTour += 1
        let tour = guideTour
        guideTravail = true; guideMessage = nil; guideEssai = .now; guideEtape = "Préparation…"
        defer { if tour == guideTour { guideTravail = false; guideEtape = nil } }
        func noms() -> Set<String> { Set(vitrine.tousPostes.flatMap { $0.variantes.compactMap(\.epg) }) }
        // Juste après une mise à jour, les chaînes ne sont pas encore reliées à la grille : le catalogue passe d'abord.
        if noms().isEmpty, force {
            guideEtape = "Mise à jour des chaînes…"
            if chargement { for _ in 0..<240 where chargement && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)) } } else { await actualiser() }
        }
        let canaux = noms()
        guard tour == guideTour, !Task.isCancelled else { return }
        guard !canaux.isEmpty else { if force { guideMessage = "Ton fournisseur ne relie pas ses chaînes à une grille complète. Le programme s'affiche quand même, chaîne par chaîne." }; return }
        let c = URLSessionConfiguration.ephemeral
        // Certains serveurs préparent le fichier plusieurs minutes avant d'envoyer le premier octet.
        c.timeoutIntervalForRequest = 240; c.timeoutIntervalForResource = 1200
        c.allowsExpensiveNetworkAccess = force || !guideWifi; c.allowsConstrainedNetworkAccess = force
        guideEtape = "Le serveur prépare la grille…"
        let r = await Self.chargerGrille(u, c) { n in if tour == self.guideTour { self.guideEtape = "Téléchargement : \(ByteCountFormatter.string(fromByteCount: n, countStyle: .file))" } }
        guard tour == guideTour, !Task.isCancelled else { if case .success(let f) = r { try? FileManager.default.removeItem(at: f) }; return }
        switch r {
        case .failure(let e):
            // Pas de Wi-Fi : rien n'a été téléchargé, on peut réessayer bientôt.
            guideEssai = .now.addingTimeInterval(-5.5 * 3600)
            if force { guideMessage = e.localizedDescription }
        case .success(let f):
            guideEtape = "Rangement des programmes…"
            let g = guideLocal
            let n = await Task.detached(priority: .userInitiated) { () -> Int in
                defer { try? FileManager.default.removeItem(at: f) }
                return g.remplir(f, canaux: canaux, de: .now.addingTimeInterval(-86400), a: .now.addingTimeInterval(8 * 86400))
            }.value
            if n == 0 { guideMessage = "La grille envoyée par le serveur est vide ou illisible. Le programme s'affiche quand même, chaîne par chaîne." }
            guide = [:]; lireEtatGuide(); apresChangement()
        }
    }
    /// Télécharge en disant où ça en est ; l'annulation coupe la connexion.
    static func chargerGrille(_ u: URL, _ c: URLSessionConfiguration, avance: @escaping @MainActor (Int64) -> Void) async -> Result<URL, Error> {
        let s = URLSession(configuration: c)
        defer { s.invalidateAndCancel() }
        let suivi = SuiviGrille()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { suite in
                let t = s.downloadTask(with: u) { f, r, e in
                    suivi.finir()
                    if let e { suite.resume(returning: .failure(ErreurAura.reseau(e.localizedDescription))); return }
                    let code = (r as? HTTPURLResponse)?.statusCode ?? 200
                    guard code == 200, let f else { suite.resume(returning: .failure(ErreurAura.serveur(code))); return }
                    // Le fichier provisoire disparaît dès la fin de cet appel.
                    let garde = URL.temporaryDirectory.appending(path: "grille-\(UUID().uuidString).xml")
                    do { try FileManager.default.moveItem(at: f, to: garde); suite.resume(returning: .success(garde)) } catch { suite.resume(returning: .failure(error)) }
                }
                suivi.demarrer(t) { n in if n > 0 { Task { @MainActor in avance(n) } } }
                t.resume()
            }
        } onCancel: { suivi.annuler() }
    }
    func enregistrerOpenSubtitles(_ k: String?) { Coffre.secret("opensubtitles", k); openSubtitles = k.map(SousTitres.init) }

    // MARK: films et séries

    func details(_ o: Oeuvre, _ v: Version? = nil) async throws -> Details {
        let v = v ?? version(o), k = "\(o.estSerie ? "s" : "f")\(v.id)"
        if let d = fiches[k] { return d }
        guard let source else { return Details() }
        let d = o.estSerie ? try await source.details(serie: v) : try await source.details(film: v)
        fiches[k] = d
        return d
    }
    func detailsConnus(_ o: Oeuvre) -> Details? { fiches["\(o.estSerie ? "s" : "f")\(version(o).id)"] }

    /// Toutes les versions, celle à lancer en premier : choix fait à la main, sinon langue puis qualité.
    func versions(_ o: Oeuvre) -> [Version] {
        var l = Regroupement.preferer(o.versions, \.langue, choix: langue)
        if qualite == "max" { l = l.enumerated().sorted { ($1.element.poids == 4 ? 1 : 0, $0.offset) < ($0.element.poids == 4 ? 1 : 0, $1.offset) }.map(\.element) }
        if let c = o.versions.lazy.compactMap({ self.choix["v\(o.estSerie ? "s" : "f")\($0.id)"] }).first, let i = l.firstIndex(where: { $0.id == c }) { l.insert(l.remove(at: i), at: 0) }
        return l
    }
    func version(_ o: Oeuvre) -> Version { versions(o)[0] }
    func choisir(_ v: Version, _ o: Oeuvre) {
        for x in o.versions { choix["v\(o.estSerie ? "s" : "f")\(x.id)"] = v.id }
        reglages.set(choix, forKey: cle("choix"))
    }

    private func clesListe(_ o: Oeuvre) -> Set<String> { Set(o.versions.map { "\(o.estSerie ? "serie" : "film")-\($0.id)" }) }
    func estDansListe(_ o: Oeuvre) -> Bool { let k = clesListe(o); return maListe.contains { k.contains($0) } }
    func basculerListe(_ o: Oeuvre) {
        let k = clesListe(o)
        if maListe.contains(where: k.contains) { maListe.removeAll(where: k.contains) } else { maListe.insert(o.id, at: 0); visiter(o) }
        reglages.set(maListe, forKey: cle("liste")); refaire()
    }
    private func lireListe() -> [Oeuvre] {
        maListe.compactMap { k in
            guard let i = k.split(separator: "-").last.flatMap({ Int($0) }) else { return nil }
            return k.hasPrefix("film") ? vitrine.filmParId[i].map(Oeuvre.film) : vitrine.serieParId[i].map(Oeuvre.serie)
        }
    }

    /// Séries suivies (dans ma liste ou commencées) qui ont reçu quelque chose depuis la dernière visite.
    private func lireNouveaux() -> [Serie] {
        var vus = Set<Int>(), r: [Serie] = []
        let suivies = oeuvresListe.compactMap { if case .serie(let s) = $0 { s } else { nil } } + reprises.values.compactMap { $0.serie.flatMap { vitrine.serieParId[$0] } }
        for s in suivies where vus.insert(s.id).inserted {
            if let v = visites[s.cle], Double(s.ajout) > v { r.append(s) }
        }
        return r.sorted { $0.ajout > $1.ajout }
    }
    func visiter(_ o: Oeuvre) {
        guard case .serie(let s) = o else { return }
        visites[s.cle] = Date.now.timeIntervalSince1970
        reglages.set(visites, forKey: cle("visites")); refaire()
    }
    func retenirRecherche(_ t: String) {
        let t = t.trimmingCharacters(in: .whitespaces)
        guard t.count > 1 else { return }
        recherches = Array(([t] + recherches.filter { $0.lowercased() != t.lowercased() }).prefix(8))
        reglages.set(recherches, forKey: "recherches")
    }
    func oublierRecherches() { recherches = []; reglages.removeObject(forKey: "recherches") }

    // MARK: accueil et TMDB

    func ranger(_ l: [Rangee]) { rangees = l; reglages.set(Rangee.ecrire(l), forKey: "rangees") }
    func enregistrerTmdb(_ k: String?) { Coffre.secret("tmdb", k); tmdb = k.map(Tmdb.init); tendances = []; Task { await chargerTendances() } }
    func oeuvres(_ l: [Tmdb.Ref]) -> [Oeuvre] { l.compactMap { $0.serie ? vitrine.serieParTmdb[$0.id].map(Oeuvre.serie) : vitrine.filmParTmdb[$0.id].map(Oeuvre.film) } }
    private func chargerTendances() async {
        guard let tmdb else { return }
        tendances = Array(oeuvres(await tmdb.tendances()).prefix(10))
    }

    // MARK: sauvegarde (jamais le compte ni les clés)

    private static let clesSauvees = ["favoris", "recents", "liste", "reprises", "masquees", "choix", "visites", "qualite", "autoQualite", "langue", "sousTitres", "enchainer", "zapFavoris", "rangees", "guideWifi", "pauseDirect", "sauterGeneriques", "miniLecteur"]
    nonisolated static func sansImages(_ d: Data) -> Data {
        func purger(_ x: Any) -> Any {
            if let o = x as? [String: Any] { return o.filter { $0.key != "image" }.mapValues(purger) }
            return (x as? [Any])?.map(purger) ?? x
        }
        guard let o = try? JSONSerialization.jsonObject(with: d) else { return Data() }
        return (try? JSONSerialization.data(withJSONObject: purger(o))) ?? Data()
    }
    private func contenu() -> [String: Any] {
        var d: [String: Any] = ["aura": 1]
        for k in Self.clesSauvees { if let v = reglages.object(forKey: k) { d[k] = v } }
        // Les vignettes d'épisodes peuvent porter l'adresse du serveur : elles restent sur l'iPhone.
        if let x = d["reprises"] as? Data { d["reprises"] = Self.sansImages(x) }
        return d
    }
    func exporter() -> URL? {
        let u = URL.temporaryDirectory.appending(path: "Aura sauvegarde.plist")
        guard let x = try? PropertyListSerialization.data(fromPropertyList: contenu(), format: .xml, options: 0), (try? x.write(to: u)) != nil else { return nil }
        return u
    }
    /// Avec le serveur, les identifiants et les clés : uniquement dans un fichier fermé par un mot de passe.
    func exporterComplet(_ mot: String) async -> URL? {
        guard !demo, let compte = (source as? SourceXtream)?.compte, let c = try? JSONEncoder().encode(compte) else { return nil }
        await ecriture?.value
        var d = contenu(); d["compte"] = c
        var cles: [String: String] = [:]
        for k in Self.services { cles[k] = Coffre.secret(k) }
        d["cles"] = cles
        guard let x = try? PropertyListSerialization.data(fromPropertyList: d, format: .binary, options: 0) else { return nil }
        let jour = Date.now.formatted(.iso8601.year().month().day())
        return await Task.detached(priority: .userInitiated) { () -> URL? in
            let u = URL.temporaryDirectory.appending(path: "Aura complete \(jour).aura")
            guard let f = Scelle.fermer(x, mot), (try? f.write(to: u, options: .atomic)) != nil else { return nil }
            return u
        }.value
    }
    private static let services = ["tmdb", "opensubtitles"]
    static func lireFichier(_ u: URL) -> Data? {
        let acces = u.startAccessingSecurityScopedResource()
        defer { if acces { u.stopAccessingSecurityScopedResource() } }
        guard let n = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize, n < 60_000_000 else { return nil }
        return try? Data(contentsOf: u)
    }
    private static func lireContenu(_ x: Data) -> [String: Any]? {
        guard let d = try? PropertyListSerialization.propertyList(from: x, format: nil) as? [String: Any], d["aura"] != nil else { return nil }
        return d
    }
    private func appliquer(_ d: [String: Any]) {
        // Ce qui manque dans une vieille sauvegarde n'a pas été retiré : le prochain échange avec la TV repart de zéro.
        reglages.removeObject(forKey: cle("echange"))
        for k in Self.clesSauvees { if let v = d[k] { reglages.set(v, forKey: k) } }
        chargerReglages()
    }
    private func relire() { if let source { brancher(source, demo: demo); Task { await preparer() } } }
    func importer(_ x: Data) async -> Bool {
        guard let d = Self.lireContenu(x) else { return false }
        await ecriture?.value
        appliquer(d); relire()
        return true
    }
    enum Bilan: Equatable { case bon, motFaux, illisible, serveur(String) }
    private static let clesCompte = ["favoris", "recents", "liste", "reprises", "masquees", "choix", "visites"]
    /// Rien n'est touché tant que le serveur n'a pas accepté le compte. `sansCompte` : garde la connexion actuelle et ne reprend que le reste.
    func restaurer(_ x: Data, _ mot: String, sansCompte: Bool = false) async -> Bilan {
        guard let clair = await Task.detached(priority: .userInitiated, operation: { Scelle.ouvrir(x, mot) }).value else { return .motFaux }
        guard let d = Self.lireContenu(clair) else { return .illisible }
        let compte = (d["compte"] as? Data).flatMap { try? JSONDecoder().decode(Compte.self, from: $0) }
        var neuf: (Compte, InfosCompte)?
        if !sansCompte, let compte, compte != (source as? SourceXtream)?.compte {
            do { neuf = (compte, try await SourceXtream(compte: compte).infos()) } catch { return .serveur(error.localizedDescription) }
        }
        if neuf != nil, connecte { deconnecter() }
        await ecriture?.value
        // Un autre abonnement a d'autres numéros : rien de l'ancien ne doit rester mêlé au nouveau.
        if neuf != nil { for k in Self.clesCompte { reglages.removeObject(forKey: k) } }
        for (k, v) in d["cles"] as? [String: String] ?? [:] where Self.services.contains(k) { Coffre.secret(k, v) }
        appliquer(d)
        if let (c, i) = neuf { installer(c, i, demander: false) } else { relire() }
        return .bon
    }

    // MARK: reprise

    func reprise(_ m: Media) -> Reprise? { reprises[m.id] }
    func reprise(film: Film) -> Reprise? { film.versions.lazy.compactMap { self.reprises["film-\($0.id)"] }.first.flatMap { $0.terminee ? nil : $0 } }
    func reprise(_ s: Serie, _ e: Episode) -> Reprise? { reprises[s.cleEpisode(e.saison, e.numero)] }
    /// Le dernier épisode touché de la série, terminé ou non.
    func derniere(serie: Serie) -> Reprise? { reprises.values.filter { r in serie.versions.contains { $0.id == r.serie } }.max { $0.date < $1.date } }
    func noter(_ m: Media, _ position: Double, _ duree: Double) {
        // Moins d'une demi-minute : c'était un coup d'œil, pas une vraie lecture.
        // Une lecture qui s'arrête après la déconnexion écraserait l'historique conservé.
        guard connecte, !m.id.hasPrefix(Telecharge.ancien), m.retientPosition, duree > 60, position > 30 || reprises[m.id] != nil else { return }
        var r = Reprise(position: position, duree: duree, date: .now)
        switch m.contexte {
        case .film(let f, _): r.film = f.id
        case .episode(let s, let e, let suite): r.serie = s.id; r.episode = e.leger; r.suivant = suite.first?.leger
        default: return
        }
        reprises[m.id] = r
        if reprises.count > 8000 { for k in reprises.sorted(by: { $0.value.date < $1.value.date }).prefix(500).map(\.key) { reprises[k] = nil } }
        enregistrerReprises()
    }
    /// Retire un film, ou une série entière, de « Reprendre ». Les épisodes vus restent cochés.
    func oublier(_ x: EnCours) {
        switch x.oeuvre {
        case .film(let f): for v in f.versions { reprises["film-\(v.id)"] = nil }
        case .serie(let s): for (k, r) in reprises where s.versions.contains(where: { $0.id == r.serie }) { if r.terminee { reprises[k]?.suivant = nil } else { reprises[k] = nil } }
        }
        enregistrerReprises()
    }
    func marquerVu(_ f: Film, _ vu: Bool) {
        for v in f.versions { reprises["film-\(v.id)"] = nil }
        if vu { reprises["film-\(f.id)"] = Reprise(film: f.id, position: 5400, duree: 5400, date: .now) }
        enregistrerReprises()
    }
    func marquerVu(_ l: [Episode], _ s: Serie, _ vu: Bool, parmi tous: [Episode] = []) {
        for (i, e) in l.enumerated() {
            let d = Double(e.duree ?? 2700)
            // Le dernier de la liste est le plus récent : la série reprend juste après lui.
            reprises[s.cleEpisode(e.saison, e.numero)] = vu ? Reprise(serie: s.id, episode: e.leger, suivant: tous.firstIndex { $0.id == e.id }.flatMap { $0 + 1 < tous.count ? tous[$0 + 1].leger : nil }, position: d, duree: d, date: .now.addingTimeInterval(Double(i - l.count) / 100)) : nil
        }
        enregistrerReprises()
    }
    /// Encodage et écriture hors du fil de l'écran, dans l'ordre des changements.
    private func enregistrerReprises() {
        refaire()
        let r = reprises, k = cle("reprises"), avant = ecriture
        nonisolated(unsafe) let u = reglages
        ecriture = Task.detached(priority: .utility) { await avant?.value; if let d = try? JSONEncoder().encode(r) { u.set(d, forKey: k) } }
    }
    func finirEcritures() async { await ecriture?.value; await garderAccueil() }

    struct EnCours: Identifiable, Equatable { let id: String; let titre: String; let detail: String; let image: String?; let graine: Int; let avancement: Double; let oeuvre: Oeuvre; let episode: Episode? }
    /// Films entamés et, pour chaque série, le dernier épisode entamé ou le suivant à voir.
    private func lireEnCours() -> [EnCours] {
        var series = Set<Int>(), r: [EnCours] = []
        for (k, x) in reprises.sorted(by: { $0.value.date > $1.value.date }) {
            if let i = x.film, let f = vitrine.filmParId[i], !x.terminee {
                r.append(EnCours(id: k, titre: f.titre, detail: "Reste \(Int(x.duree - x.position).dureeLisible)", image: f.affiche, graine: f.id, avancement: x.avancement, oeuvre: .film(f), episode: nil))
            } else if let i = x.serie, let e = x.episode, let s = vitrine.serieParId[i], series.insert(s.id).inserted {
                if x.terminee {
                    if let n = x.suivant { r.append(EnCours(id: k, titre: s.titre, detail: "À suivre · \(n.code)", image: n.image ?? s.fond ?? s.affiche, graine: n.id, avancement: 0, oeuvre: .serie(s), episode: n)) }
                    continue
                }
                r.append(EnCours(id: k, titre: s.titre, detail: e.code, image: e.image ?? s.fond ?? s.affiche, graine: e.id, avancement: x.avancement, oeuvre: .serie(s), episode: e))
            }
            if r.count == 15 { break }
        }
        return r
    }

    // MARK: de quoi lire

    /// Toutes les qualités, celle à lancer en premier : choix fait à la main pour cette chaîne, sinon le réglage.
    func variantes(_ p: Poste) -> [Chaine] {
        var l = p.variantes
        func devant(_ poids: Int) { l = l.filter { $0.poids == poids } + l.filter { $0.poids != poids } }
        if qualite == "max" { devant(4) }
        if qualite == "eco", let m = l.map(\.poids).filter({ $0 > 0 }).min() { devant(m) }
        if let c = choix["p" + p.groupe], l.contains(where: { $0.poids == c }) { devant(c) }
        return l
    }
    func choisir(_ c: Chaine?, _ p: Poste) { choix["p" + p.groupe] = c?.poids; reglages.set(choix, forKey: cle("choix")) }
    func qualiteChoisie(_ p: Poste) -> Int? { choix["p" + p.groupe] }
    /// Quand le serveur annonce qu'il ne fait pas de HLS, inutile de perdre du temps à l'essayer.
    private func trier(_ l: [Flux]) -> [Flux] {
        guard let f = infos?.formats, !f.isEmpty, !f.contains("m3u8"), !demo else { return l }
        return l.filter { $0.format != .hls } + l.filter { $0.format == .hls }
    }
    func media(_ p: Poste, variante: Int? = nil) -> Media {
        var l = variantes(p)
        if let i = l.firstIndex(where: { $0.id == variante }) { l.insert(l.remove(at: i), at: 0) }
        return Media(id: "poste-\(p.id)", titre: p.nom, sousTitre: programmesConnus(p).first?.titre ?? "", image: p.logo, contexte: .poste(p),
              flux: l.flatMap { trier(source?.flux(.chaine($0)) ?? []) })
    }
    func media(_ p: Poste, rediffusion g: Programme) -> Media {
        let l = variantes(p).filter { $0.archive > 0 }
        return Media(id: "redif-\(p.id)-\(Int(g.debut.timeIntervalSince1970))", titre: g.titre, sousTitre: "\(p.nom), \(g.debut.heure)", image: p.logo, contexte: .rediffusion(p, g),
                     flux: (l.isEmpty ? p.variantes : l).prefix(2).flatMap { trier(source?.flux(.rediffusion($0, g)) ?? []) })
    }
    func media(_ f: Film, _ v: Version? = nil) -> Media {
        var l = versions(.film(f))
        if let v, let i = l.firstIndex(of: v) { l.insert(l.remove(at: i), at: 0) }
        // Une autre version choisie à la main passe devant le fichier gardé sur l'iPhone.
        var cles = f.versions.map { "film-\($0.id)" }
        if let k = cles.first(where: { fichierLocal($0) != nil }), let gardee = versionLocale(k) {
            let voulue = v?.id ?? f.versions.lazy.compactMap { self.choix["vf\($0.id)"] }.first
            if let voulue, voulue != gardee, Reseau.partage.enLigne { cles = [] } else if let i = l.firstIndex(where: { $0.id == gardee }) { l.insert(l.remove(at: i), at: 0) }
        }
        // La version choisie, puis une autre en secours si son fichier manque.
        return Media(id: f.cleListe, titre: f.titre, sousTitre: [f.annee.map(String.init), l.count > 1 ? l[0].nom : nil].compactMap { $0 }.joined(separator: " · "), image: f.affiche, contexte: .film(f, l[0]),
                     flux: telecharge(cles) + l.prefix(2).flatMap { source?.flux(.film($0)) ?? [] })
    }
    func media(_ s: Serie, _ e: Episode, _ tous: [Episode]) -> Media {
        let suite = tous.firstIndex { $0.id == e.id }.map { Array(tous[($0 + 1)...]) } ?? []
        let k = s.cleEpisode(e.saison, e.numero)
        return Media(id: k, titre: s.titre, sousTitre: "\(e.code) · \(e.titre)", image: s.affiche, contexte: .episode(s, e, suite: suite), flux: telecharge([k]) + (source?.flux(.episode(e)) ?? []))
    }
    /// Le fichier gardé sur l'iPhone passe devant : il marche dans l'avion et n'occupe pas l'abonnement.
    private func telecharge(_ cles: [String]) -> [Flux] {
        cles.lazy.compactMap(fichierLocal).first.map(Self.locaux) ?? []
    }
    static func locaux(_ u: URL) -> [Flux] {
        let f = Flux.format(u.pathExtension), vlc = Flux(url: u, moteur: .vlc, format: f)
        return f == .mp4 ? [Flux(url: u, moteur: .natif, format: f), vlc] : [vlc]
    }
    func adresse(_ t: Telecharge) -> URL? { (t.version.flatMap { source?.flux(.film($0)) } ?? t.episode.flatMap { source?.flux(.episode($0)) })?.first?.url }

    // MARK: échange avec Aura TV

    private static let genres = [("fav_live", "poste-"), ("fav_vod", "film-"), ("fav_series", "serie-")]
    /// Toutes les versions d'un titre ou d'une chaîne se rejoignent sur la même clé.
    private func commune(_ prefixe: String, _ id: Int) -> String {
        switch prefixe {
        case "poste-": prefixe + "\(vitrine.posteParChaine[id]?.id ?? id)"
        case "film-": prefixe + "\(vitrine.filmParId[id]?.id ?? id)"
        default: prefixe + "\(vitrine.serieParId[id]?.id ?? id)"
        }
    }
    private static func numero(_ k: String) -> Int? { k.split(separator: "-").last.flatMap { Int($0) } }
    private var partages: Set<String> {
        Set(favoris.map { commune("poste-", $0) } + maListe.compactMap { k in Self.numero(k).map { commune(k.hasPrefix("film") ? "film-" : "serie-", $0) } })
    }
    private func partages(_ v: Echange.Valeurs) -> Set<String> { Set(Self.genres.flatMap { g in Echange.ensemble(v, g.0).compactMap { Int($0) }.map { commune(g.1, $0) } }) }
    /// Fusionne ce que la TV envoie avec ce que l'iPhone a déjà ; rend un résumé lisible.
    func recevoir(_ v: Echange.Valeurs) async -> String {
        await attendreTout()
        let ici = partages, la = partages(v), avant = (reglages.stringArray(forKey: cle("echange"))).map(Set.init)
        let tout = Echange.fusionner(ici: ici, la: la, avant: avant)
        // Un retrait fait ici, pas encore renvoyé à la TV, doit rester un retrait au prochain échange.
        reglages.set(Array(la.intersection(tout.union(avant ?? []))), forKey: cle("echange"))
        let neufs = tout.subtracting(ici).sorted()
        favoris = favoris.filter { tout.contains(commune("poste-", $0)) } + neufs.filter { $0.hasPrefix("poste-") }.compactMap(Self.numero)
        maListe = maListe.filter { k in Self.numero(k).map { tout.contains(commune(k.hasPrefix("film") ? "film-" : "serie-", $0)) } ?? false } + neufs.filter { !$0.hasPrefix("poste-") }
        reglages.set(favoris, forKey: cle("favoris")); reglages.set(maListe, forKey: cle("liste"))
        let vus = Echange.ensemble(v, "watched")
        var n = 0
        for e in Echange.reprises(v) {
            let p = e.cle.split(separator: ":").compactMap { Int($0) }
            if e.cle.hasPrefix("vod:"), let f = p.first.flatMap({ vitrine.filmParId[$0] }), e.duree > 60 {
                let k = f.versions.map { "film-\($0.id)" }
                if (k.compactMap { reprises[$0]?.date }.max() ?? .distantPast) < e.date {
                    for x in k { reprises[x] = nil }
                    reprises[f.cleListe] = Reprise(film: f.id, position: e.position, duree: e.duree, date: e.date); n += 1
                }
            } else if e.cle.hasPrefix("ep:"), p.count == 2, let s = vitrine.serieParId[p[0]], let version = s.versions.first(where: { $0.id == p[0] }),
                      let l = try? await details(.serie(s), version).episodes, let i = l.firstIndex(where: { $0.id == p[1] }) {
                for x in l where vus.contains("ep:\(p[0]):\(x.id)") && reprises[s.cleEpisode(x.saison, x.numero)] == nil {
                    let d = Double(x.duree ?? 2700)
                    reprises[s.cleEpisode(x.saison, x.numero)] = Reprise(serie: s.id, episode: x.leger, position: d, duree: d, date: e.date.addingTimeInterval(-86400))
                }
                guard (derniere(serie: s)?.date ?? .distantPast) < e.date else { continue }
                if e.suivant {
                    guard i > 0 else { continue }
                    let a = l[i - 1], d = Double(a.duree ?? 2700)
                    reprises[s.cleEpisode(a.saison, a.numero)] = Reprise(serie: s.id, episode: a.leger, suivant: l[i].leger, position: d, duree: d, date: e.date); n += 1
                } else if e.duree > 60 {
                    reprises[s.cleEpisode(l[i].saison, l[i].numero)] = Reprise(serie: s.id, episode: l[i].leger, suivant: i + 1 < l.count ? l[i + 1].leger : nil, position: e.position, duree: e.duree, date: e.date); n += 1
                }
            }
        }
        for k in vus where k.hasPrefix("vod:") {
            if let f = Int(k.dropFirst(4)).flatMap({ vitrine.filmParId[$0] }), !f.versions.contains(where: { reprises["film-\($0.id)"] != nil }) { reprises[f.cleListe] = Reprise(film: f.id, position: 6000, duree: 6000, date: .now.addingTimeInterval(-30 * 86400)) }
        }
        enregistrerReprises()
        let c = neufs.filter { $0.hasPrefix("poste-") }.count, t = neufs.count - c
        let l = [c > 0 ? "\(c) chaîne\(c > 1 ? "s" : "") favorite\(c > 1 ? "s" : "")" : nil, t > 0 ? "\(t) titre\(t > 1 ? "s" : "") dans ta liste" : nil, n > 0 ? "\(n) reprise\(n > 1 ? "s" : "")" : nil].compactMap { $0 }
        return l.isEmpty ? "Tout était déjà à jour." : "Ajouté : " + l.joined(separator: ", ") + "."
    }
    /// Les réglages de la TV tels qu'elle les a envoyés, avec nos favoris, notre liste et nos reprises.
    func completer(_ v: Echange.Valeurs) -> Echange.Valeurs {
        var r = v
        let tout = partages
        for g in Self.genres {
            let la = Echange.ensemble(v, g.0).filter { Int($0).map { tout.contains(commune(g.1, $0)) } ?? true }
            let connus = Set(la.compactMap { Int($0) }.map { commune(g.1, $0) })
            r[g.0] = .ensemble(la.union(tout.filter { $0.hasPrefix(g.1) && !connus.contains($0) }.compactMap(Self.numero).map(String.init)))
        }
        var entrees = Dictionary(Echange.reprises(v).map { ($0.cle, $0) }, uniquingKeysWith: { a, _ in a }), vus = Echange.ensemble(v, "watched")
        for x in reprises.values {
            if let f = x.film.flatMap({ vitrine.filmParId[$0] }) {
                let k = f.versions.map { "vod:\($0.id)" }
                if x.terminee { vus.insert(k[0]) }
                guard (k.compactMap { entrees[$0]?.date }.max() ?? .distantPast) < x.date else { continue }
                for y in k { entrees[y] = nil }
                if !x.terminee { entrees[k[0]] = .init(cle: k[0], position: x.position, duree: x.duree, date: x.date, titre: f.titre, image: f.affiche ?? "") }
            } else if let s = x.serie.flatMap({ vitrine.serieParId[$0] }), let e = x.episode {
                let sid = version(.serie(s)).id
                if x.terminee { vus.insert("ep:\(sid):\(e.id)") }
                guard derniere(serie: s) == x else { continue }
                let siens = entrees.keys.filter { k in s.versions.contains { k.hasPrefix("ep:\($0.id):") } }
                guard (siens.compactMap { entrees[$0]?.date }.max() ?? .distantPast) < x.date else { continue }
                for y in siens { entrees[y] = nil }
                if let n = x.terminee ? x.suivant : e {
                    let k = "ep:\(sid):\(n.id)"
                    entrees[k] = .init(cle: k, position: x.terminee ? 0 : x.position, duree: x.terminee ? 0 : x.duree, date: x.date, titre: s.titre, image: s.affiche ?? "", detail: "S\(n.saison) E\(n.numero) · \(n.titre)", suivant: x.terminee)
                }
            }
        }
        r["continue"] = .texte(Echange.texte(Array(entrees.values)))
        if !vus.isEmpty { r["watched"] = .ensemble(vus) }
        return r
    }
    /// La TV a bien reçu : les deux appareils ont la même chose.
    func retenirEchange() { reglages.set(Array(partages), forKey: cle("echange")) }

    // MARK: cache des listes, pour un affichage immédiat au lancement

    /// Trois morceaux lus en même temps : l'accueil s'ouvre plus vite qu'avec un seul fichier.
    private nonisolated static func fichier(_ n: String) -> URL { URL.cachesDirectory.appending(path: "catalogue-4-\(n).json") }
    @discardableResult func ecrireCache() -> Task<Void, Never> {
        let c = catalogue
        return Task.detached(priority: .utility) {
            var d = Catalogue(), f = Catalogue(), s = Catalogue()
            d.categoriesDirect = c.categoriesDirect; d.postes = c.postes; d.date = c.date
            f.categoriesFilms = c.categoriesFilms; f.films = c.films; s.categoriesSeries = c.categoriesSeries; s.series = c.series
            for (n, x) in [("direct", d), ("films", f), ("series", s)] { if let j = try? JSONEncoder().encode(x) { try? j.write(to: Self.fichier(n), options: .atomic) } }
            try? FileManager.default.removeItem(at: Self.ancien)
        }
    }
    /// Jours couverts par la grille gardée sur l'iPhone.
    var joursGuide: Int { demo ? 1 : guideFin.map { min(7, max(0, Calendar.current.dateComponents([.day], from: .now, to: $0).day ?? 0)) } ?? 0 }
    /// Ce que l'accueil montre en ce moment, pour le prochain lancement.
    func garderAccueil() async {
        guard !demo, connecte, !partiel, !catalogue.postes.isEmpty || !catalogue.films.isEmpty else { return }
        let v = vitrine, c = catalogue, p = favoris + recents
        let l = maListe.compactMap { k in Self.numero(k).map { (k.hasPrefix("film"), $0) } }
        let f = l.filter(\.0).map(\.1) + reprises.values.compactMap(\.film), s = l.filter { !$0.0 }.map(\.1) + reprises.values.compactMap(\.serie)
        await Task.detached(priority: .utility) {
            if let j = try? JSONEncoder().encode(v.tranche(c, postes: p, films: f, series: s)) { try? j.write(to: Self.fichier("accueil"), options: .atomic) }
        }.value
    }
    /// Le cache de la version 0.3, lu une dernière fois après la mise à jour.
    private nonisolated static var ancien: URL { URL.cachesDirectory.appending(path: "catalogue-3.plist") }
    private nonisolated static func lireAncien() async -> Catalogue? {
        await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: ancien)).flatMap { try? PropertyListDecoder().decode(Catalogue.self, from: $0) } }.value
    }
    private nonisolated static func lire(_ n: String) async -> Catalogue? {
        await Task.detached(priority: .userInitiated) { decoder(n) }.value
    }
    private nonisolated static func decoder(_ n: String) -> Catalogue? { (try? Data(contentsOf: fichier(n))).flatMap { try? JSONDecoder().decode(Catalogue.self, from: $0) } }
    private func lireCache() async {
        let m = Set(reglages.stringArray(forKey: "masquees") ?? []), a = reglages.bool(forKey: "adulte")
        async let direct = Self.lire("direct")
        async let films = Self.lire("films")
        async let series = Self.lire("series")
        let (d, f, s) = await (direct, films, series)
        let complet: Catalogue
        if var c = d {
            // Un morceau manquant : tout est relu au serveur dès l'ouverture.
            if let f { c.categoriesFilms = f.categoriesFilms; c.films = f.films } else { c.date = .distantPast }
            if let s { c.categoriesSeries = s.categoriesSeries; c.series = s.series } else { c.date = .distantPast }
            complet = c
        } else if let a = await Self.lireAncien() { complet = a } else { return }
        // Déconnecté pendant la lecture : ces listes sont celles de l'ancien compte.
        guard !Task.isCancelled else { return }
        catalogue = complet; noterGuide()
        // Le cache d'une version précédente ne sait pas relier les chaînes à la grille complète.
        if guideConnu, !complet.postes.contains(where: { $0.epg != nil }) { catalogue.date = .distantPast }
        let v = await Task.detached(priority: .userInitiated) { Vitrine.preparer(complet, masquees: m, adulte: a) }.value
        guard !Task.isCancelled else { return }
        preparation += 1; vitrine = v; vitrine.numero = preparation
    }
    private func effacerCache() {
        for n in ["direct", "films", "series", "accueil"] { try? FileManager.default.removeItem(at: Self.fichier(n)) }
        arreterGuide(); guideLocal.vider(); lireEtatGuide(); guideEssai = .distantPast
        for n in ["chaines.json", "catalogue-2.plist", "catalogue-3.plist"] { try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: n)) }
    }
}

/// Les rangées de l'accueil, dans l'ordre choisi.
struct Rangee: Hashable, Identifiable {
    enum Genre: String, CaseIterable {
        case reprendre, chaines, sport, episodes, liste, tendances, films, series, filmsNotes, seriesNotees, rayons
        var nom: String {
            switch self {
            case .reprendre: "Reprendre"; case .chaines: "Tes chaînes en direct"; case .sport: "Sport du jour"; case .episodes: "Nouveaux épisodes"; case .liste: "Ma liste"; case .tendances: "Top 10 de la semaine"
            case .films: "Nouveaux films"; case .series: "Nouvelles séries"; case .filmsNotes: "Films les mieux notés"; case .seriesNotees: "Séries les mieux notées"; case .rayons: "Rayons de films"
            }
        }
    }
    let genre: Genre
    var visible = true
    var id: Genre { genre }
    /// Une rangée ajoutée par une mise à jour apparaît à la fin.
    static func lire(_ s: String?) -> [Rangee] {
        var r: [Rangee] = []
        for m in (s ?? "").split(separator: ",") {
            let cache = m.hasPrefix("-")
            if let g = Genre(rawValue: String(cache ? m.dropFirst() : m)), !r.contains(where: { $0.genre == g }) { r.append(Rangee(genre: g, visible: !cache)) }
        }
        return r + Genre.allCases.filter { g in !r.contains { $0.genre == g } }.map { Rangee(genre: $0) }
    }
    static func ecrire(_ l: [Rangee]) -> String { l.map { ($0.visible ? "" : "-") + $0.genre.rawValue }.joined(separator: ",") }
}

/// Suit une tâche de téléchargement depuis n'importe quel fil.
private final class SuiviGrille: @unchecked Sendable {
    private let verrou = NSLock()
    private var tache: URLSessionDownloadTask?
    private var minuteur: DispatchSourceTimer?
    private var annule = false
    func demarrer(_ t: URLSessionDownloadTask, _ f: @escaping @Sendable (Int64) -> Void) {
        verrou.lock(); defer { verrou.unlock() }
        tache = t
        if annule { t.cancel(); return }
        let m = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        m.schedule(deadline: .now() + 0.5, repeating: 0.5); m.setEventHandler { f(t.countOfBytesReceived) }; m.resume(); minuteur = m
    }
    func finir() { verrou.lock(); minuteur?.cancel(); minuteur = nil; tache = nil; verrou.unlock() }
    func annuler() { verrou.lock(); annule = true; let t = tache; verrou.unlock(); t?.cancel() }
}
