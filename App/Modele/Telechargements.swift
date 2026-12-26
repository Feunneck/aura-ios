import Foundation
import Observation
import UIKit

/// Un film ou un épisode gardé sur l'iPhone. L'adresse n'y figure pas : elle contient les identifiants.
struct Telecharge: Codable, Identifiable, Hashable, Sendable {
    enum Etat: String, Codable, Sendable { case attente, encours, pause, fini, erreur }
    /// Film gardé d'un autre fournisseur : son numéro désigne un autre titre ici.
    static let ancien = "ancien-"
    var id: String
    let titre: String
    let sousTitre: String
    let image: String?
    var film: Film?
    var version: Version?
    var serie: Serie?
    var episode: Episode?
    var fichier: String
    var octets: Int64 = 0
    var total: Int64 = 0
    var etat = Etat.attente
    var motif: String?
    /// Le serveur sait-il reprendre au milieu ? nil tant qu'il n'a pas répondu.
    var plage: Bool?
    var ajout = Date.now
    var avancement: Double { etat == .fini ? 1 : total > 0 ? min(1, Double(octets) / Double(total)) : 0 }
    var oeuvre: Oeuvre? { film.map(Oeuvre.film) ?? serie.map(Oeuvre.serie) }
}

/// File de téléchargements : un seul à la fois, et jamais pendant une lecture, car l'abonnement n'accepte souvent qu'une connexion.
///
/// Appli ouverte, une connexion ordinaire écrit dans « x.part » : iOS bride fortement ses téléchargements d'arrière-plan en données cellulaires.
/// Appli fermée ou écran éteint, la suite passe à iOS par morceaux de 48 Mo, recollés dans l'ordre. Ce qui est sur le disque n'est jamais redemandé.
@MainActor @Observable
final class Telechargements: NSObject, URLSessionDownloadDelegate {
    private(set) var liste: [Telecharge] = [] { didSet { let k = Set(liste.map(\.id)); if k != cles { cles = k } } }
    /// Ce qui est dans la liste, sans la progression : un écran qui la lit ne se redessine pas à chaque mégaoctet.
    private(set) var cles: Set<String> = []
    /// Le réglage vaut aussi pour ce qui est déjà lancé.
    var wifiSeul: Bool { didSet {
        guard wifiSeul != oldValue else { return }
        UserDefaults.standard.set(wifiSeul, forKey: "telechargements.wifi")
        recommencer()
    } }
    var attendWifi: Bool { wifiSeul && Reseau.partage.cellulaire }
    /// Une lecture par internet est en cours : la file attend.
    private(set) var bloque = false
    /// Octets par seconde ; nil quand rien n'arrive.
    private(set) var vitesse: Double?
    @ObservationIgnored var adresse: (Telecharge) -> URL? = { _ in nil }
    @ObservationIgnored var diagnostiquer: () async -> (texte: String, sur: Bool)? = { nil }
    @ObservationIgnored private var fond: URLSession!
    @ObservationIgnored private var vive: URLSession!
    @ObservationIgnored private let ecrivain = Ecrivain()
    /// Ce qui se télécharge, et par où : `tache` au premier plan, `attendus` confiés à iOS.
    @ObservationIgnored private var courant: String?
    @ObservationIgnored private var tache: URLSessionDataTask?
    @ObservationIgnored private var attendus: [String: Int64] = [:]
    @ObservationIgnored private var confiees: [String: URLSessionTask] = [:]
    @ObservationIgnored private var tour = 0
    @ObservationIgnored private var essais = 0
    @ObservationIgnored private var essaisFond = 0
    @ObservationIgnored private var prefere: String?
    @ObservationIgnored private var mesure = (depuis: 0.0, octets: Int64(0))
    @ObservationIgnored private var pret = false
    @ObservationIgnored private(set) var actif = true
    @ObservationIgnored static var finFond: (() -> Void)?
    static let nomSession = "io.aura.lecteur.telechargements"
    static let morceau: Int64 = 48_000_000
    @ObservationIgnored private let dossier: URL

    init(dossier: URL = URL.applicationSupportDirectory.appending(path: "Telechargements"), configuration: URLSessionConfiguration? = nil, session: String = nomSession) {
        self.dossier = dossier
        wifiSeul = UserDefaults.standard.object(forKey: "telechargements.wifi") as? Bool ?? true
        super.init()
        // Lisible iPhone verrouillé : la télé continue de lire le film téléchargé, et iOS de compléter les autres.
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        // Un film se retélécharge : inutile de l'envoyer dans la sauvegarde iCloud de l'iPhone.
        var d = dossier, v = URLResourceValues(); v.isExcludedFromBackup = true; try? d.setResourceValues(v)
        if let x = try? Data(contentsOf: index), let l = try? JSONDecoder().decode([Telecharge].self, from: x) { liste = l; cles = Set(l.map(\.id)) }
        // Les reprises des versions d'avant contenaient l'adresse, et l'interdiction des données cellulaires.
        for u in contenu where u.pathExtension == "reprise" { try? FileManager.default.removeItem(at: u) }
        for i in liste.indices where liste[i].etat != .fini { liste[i].octets = surDisque(liste[i]) }
        let entetes = ["User-Agent": "Aura/0.9 (iPhone)", "Accept-Encoding": "identity"]
        let f = (configuration?.copy() as? URLSessionConfiguration) ?? .background(withIdentifier: session)
        f.isDiscretionary = false; f.sessionSendsLaunchEvents = true; f.httpMaximumConnectionsPerHost = 1; f.httpAdditionalHeaders = entetes
        fond = URLSession(configuration: f, delegate: self, delegateQueue: .main)
        let c = (configuration?.copy() as? URLSessionConfiguration) ?? .ephemeral
        c.httpMaximumConnectionsPerHost = 1; c.waitsForConnectivity = true; c.timeoutIntervalForRequest = 40; c.urlCache = nil; c.httpAdditionalHeaders = entetes
        vive = ecrivain.session(c)
        Task {
            // Une tâche d'une version d'avant ne porte que l'identifiant : elle est refaite.
            for t in await fond.allTasks { if let n = t.taskDescription, let m = Self.lire(n), trouver(m.id) != nil, courant == nil || courant == m.id { courant = m.id; attendus[n] = 0; confiees[n] = t } else { t.cancel() } }
            for x in liste where x.etat == .encours && x.id != courant { changer(x.id) { $0.etat = .attente } }
            for x in liste where x.etat == .fini && !FileManager.default.fileExists(atPath: fichier(x).path) { changer(x.id) { $0.etat = .erreur; $0.motif = "Fichier disparu"; $0.octets = 0 } }
            // Laisse arriver ce qu'iOS a fini sans l'appli avant de relancer la file.
            try? await Task.sleep(for: .milliseconds(700))
            actif = UIApplication.shared.applicationState != .background
            pret = true
            if actif || bloque || courant == nil { recommencer() }
        }
    }
    private var index: URL { dossier.appending(path: "liste.json") }
    private var contenu: [URL] { (try? FileManager.default.contentsOfDirectory(at: dossier, includingPropertiesForKeys: nil)) ?? [] }
    private func fichier(_ t: Telecharge) -> URL { dossier.appending(path: t.fichier) }
    private func partie(_ t: Telecharge) -> URL { dossier.appending(path: t.fichier + ".part") }
    private func morceau(_ t: Telecharge, _ debut: Int64) -> URL { dossier.appending(path: "\(t.fichier).\(debut).morceau") }
    private func enregistrer() { if let d = try? JSONEncoder().encode(liste) { try? d.write(to: index, options: .atomic) } }
    private func changer(_ id: String, _ f: (inout Telecharge) -> Void) { if let i = liste.firstIndex(where: { $0.id == id }) { f(&liste[i]); enregistrer() } }
    private static func taille(_ u: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
    private static var temps: Double { ProcessInfo.processInfo.systemUptime }

    // MARK: ce que les écrans demandent

    func trouver(_ id: String) -> Telecharge? { liste.first { $0.id == id } }
    func trouver(_ f: Film) -> Telecharge? { let k = Set(f.versions.map { "film-\($0.id)" }); return liste.first { k.contains($0.id) } }
    func cle(_ f: Film) -> String? { f.versions.lazy.map { "film-\($0.id)" }.first(where: cles.contains) }
    func local(_ id: String) -> URL? { trouver(id).flatMap { $0.etat == .fini ? fichier($0) : nil } }
    var place: Int64 { liste.reduce(0) { $0 + ($1.etat == .fini ? $1.total : $1.octets) } }

    func ajouter(_ m: Media) {
        guard trouver(m.id) == nil, let f = m.flux.first(where: { !$0.url.isFileURL }) else { return }
        let nom = String(m.id.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }.suffix(90))
        var t = Telecharge(id: m.id, titre: m.titre, sousTitre: m.sousTitre, image: m.image, fichier: nom + "." + (f.url.pathExtension.isEmpty ? "mp4" : f.url.pathExtension))
        if liste.contains(where: { $0.fichier == t.fichier }) { t.fichier = String(UUID().uuidString.prefix(8)) + "-" + t.fichier }
        switch m.contexte {
        case .film(let f, let v): t.film = f; t.version = v
        case .episode(let s, let e, _): t.serie = s; t.episode = e
        default: return
        }
        effacer(t)
        liste.append(t); enregistrer(); avancer()
    }
    func retirer(_ id: String) {
        guard let t = trouver(id) else { return }
        if courant == id { arreter() }
        effacer(t); try? FileManager.default.removeItem(at: fichier(t))
        liste.removeAll { $0.id == id }; enregistrer(); avancer()
    }
    func basculer(_ id: String) {
        guard let t = trouver(id) else { return }
        switch t.etat {
        case .encours: arreter(); changer(id) { $0.etat = .pause }
        case .attente: changer(id) { $0.etat = .pause }
        case .pause, .erreur: changer(id) { $0.etat = .attente; $0.motif = nil }
        case .fini: return
        }
        avancer()
    }
    /// Rend vrai si une connexion vient d'être libérée.
    @discardableResult func bloquer(_ oui: Bool) -> Bool {
        guard oui != bloque else { return false }
        bloque = oui
        guard oui else { avancer(); return false }
        guard let id = courant else { return false }
        arreter(); prefere = id; changer(id) { $0.etat = .attente }
        return true
    }
    /// L'appli passe au premier plan ou le quitte : le téléchargement change de main sans rien perdre d'écrit.
    func premierPlan(_ oui: Bool) {
        guard oui != actif else { return }
        actif = oui; essaisFond = 0
        guard pret else { return }
        if oui { reprendreInterrompus() }
        // Sortie brève (répondre à un message) : la connexion en cours tient encore un peu et rien n'est coupé.
        guard oui else { if tache != nil, sursis > 0 { patienter() } else { recommencer() }; return }
        if courant != nil, attendus.isEmpty { return }
        // iOS livre d'abord ce qu'il a terminé pendant l'absence.
        Task { try? await Task.sleep(for: .milliseconds(700)); if actif, courant == nil || !attendus.isEmpty { recommencer() } }
    }
    @ObservationIgnored var sursis = 20.0
    private func patienter() {
        let app = UIApplication.shared
        var garde = UIBackgroundTaskIdentifier.invalid
        func finir() { guard garde != .invalid else { return }; if !actif, courant != nil, attendus.isEmpty { recommencer() }; app.endBackgroundTask(garde); garde = .invalid }
        garde = app.beginBackgroundTask { MainActor.assumeIsolated { finir() } }
        guard garde != .invalid else { recommencer(); return }
        Task { for _ in 0..<Int(sursis * 2) where !actif && garde != .invalid { try? await Task.sleep(for: .milliseconds(500)) }; finir() }
    }

    // MARK: la file

    private func recommencer() {
        if let id = courant { arreter(); prefere = id; changer(id) { if $0.etat == .encours { $0.etat = .attente } } }
        avancer()
    }
    private func arreter() {
        tour += 1; vitesse = nil; essais = 0
        if let t = tache { ecrivain.lacher(t); t.cancel(); tache = nil }
        // Une par une : un « tout arrêter » asynchrone emporterait aussi les suivantes.
        attendus = [:]; for t in confiees.values { t.cancel() }; confiees = [:]
        if let x = courant.flatMap(trouver) { changer(x.id) { $0.octets = surDisque(x) } }
        courant = nil
    }
    private func avancer() {
        guard pret, !bloque, courant == nil, let x = liste.first(where: { $0.etat == .attente && $0.id == prefere }) ?? liste.first(where: { $0.etat == .attente }), let u = adresse(x) else { return }
        prefere = nil
        guard libre > max(500_000_000, x.total - x.octets + 300_000_000) else { changer(x.id) { $0.etat = .erreur; $0.motif = "Plus assez de place sur l'iPhone" }; avancer(); return }
        courant = x.id
        changer(x.id) { $0.etat = .encours; $0.motif = nil }
        tour += 1
        recoller(x) { x in self.poursuivre(x, u) }
    }
    private func poursuivre(_ x: Telecharge, _ u: URL) { if complet(x) { finir(x) } else if actif { demander(x, u) } else { confier(x, u) } }
    private func requete(_ u: URL, _ plage: String?) -> URLRequest {
        var r = URLRequest(url: u)
        r.allowsCellularAccess = !wifiSeul; r.allowsExpensiveNetworkAccess = !wifiSeul
        if let plage { r.setValue("bytes=" + plage, forHTTPHeaderField: "Range") }
        return r
    }
    private func echouer(_ id: String, _ motif: String) { arreter(); changer(id) { $0.etat = .erreur; $0.motif = motif }; avancer()
        guard motif == Self.refus else { return }
        Task { if let d = await diagnostiquer(), trouver(id)?.motif == motif { changer(id) { $0.motif = d.texte } } }
    }
    private static let refus = "Accès refusé par le serveur", interrompu = "Téléchargement interrompu"
    private static func motif(_ code: Int) -> String { [401, 403].contains(code) ? refus : "Le serveur n'a pas envoyé la vidéo" }
    private var libre: Int64 { (try? URL(filePath: dossier.path).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max }
    /// Une panne passagère n'a pas à être relancée épisode par épisode.
    private func reprendreInterrompus() { for x in liste where x.etat == .erreur && x.motif == Self.interrompu { changer(x.id) { $0.etat = .attente; $0.motif = nil } } }
    func toutRelancer() { for x in liste where x.etat == .erreur { changer(x.id) { $0.etat = .attente; $0.motif = nil } }; avancer() }

    // MARK: le disque

    /// Morceaux livrés par iOS et pas encore recollés, dans l'ordre.
    private func morceaux(_ x: Telecharge) -> [(debut: Int64, url: URL, taille: Int64)] {
        contenu.compactMap { u in
            let n = u.lastPathComponent
            guard n.hasPrefix(x.fichier + "."), n.hasSuffix(".morceau"), let d = Int64(n.dropFirst(x.fichier.count + 1).dropLast(8)) else { return nil }
            return (d, u, Self.taille(u))
        }.sorted { $0.debut < $1.debut }
    }
    private func surDisque(_ x: Telecharge) -> Int64 { Self.taille(partie(x)) + morceaux(x).reduce(0) { $0 + $1.taille } }
    private func complet(_ x: Telecharge) -> Bool { let t = trouver(x.id)?.total ?? 0; return t > 0 && Self.taille(partie(x)) == t }
    private func effacer(_ x: Telecharge) { try? FileManager.default.removeItem(at: partie(x)); for m in morceaux(x) { try? FileManager.default.removeItem(at: m.url) } }
    /// Recolle hors du fil principal, puis rend la main si rien n'a changé entre-temps. Une seule copie à la fois.
    private func recoller(_ x: Telecharge, puis suite: @escaping @MainActor (Telecharge) -> Void) {
        let l = morceaux(x).map { ($0.debut, $0.url) }, p = partie(x), t = tour
        guard !l.isEmpty else { suite(trouver(x.id) ?? x); return }
        let app = UIApplication.shared
        var garde = UIBackgroundTaskIdentifier.invalid
        garde = app.beginBackgroundTask { app.endBackgroundTask(garde); garde = .invalid }
        Self.colle.async {
            Self.coller(l, dans: p)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                if self.tour == t, let x = self.trouver(x.id) { suite(x) }
                if garde != .invalid { app.endBackgroundTask(garde); garde = .invalid }
            } }
        }
    }
    private static let colle = DispatchQueue(label: "io.aura.lecteur.collage", qos: .utility)
    /// Interrompue, la copie laisse un début juste : la suite repart de sa longueur.
    nonisolated private static func coller(_ l: [(Int64, URL)], dans p: URL) {
        let f = FileManager.default
        func taille() -> Int64 { ((try? f.attributesOfItem(atPath: p.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
        for (debut, u) in l {
            let n = taille()
            if debut < n { try? f.removeItem(at: u); continue }
            guard debut == n else { return }
            if n == 0 { try? f.removeItem(at: p); guard (try? f.moveItem(at: u, to: p)) != nil else { return }; continue }
            guard let e = try? FileHandle(forWritingTo: p), let s = try? FileHandle(forReadingFrom: u) else { return }
            defer { try? e.close(); try? s.close() }
            do {
                try e.seekToEnd()
                while let d = try autoreleasepool(invoking: { try s.read(upToCount: 4_000_000) }), !d.isEmpty { try e.write(contentsOf: d) }
                try f.removeItem(at: u)
            } catch { try? e.truncate(atOffset: UInt64(n)); return }
        }
    }
    private func finir(_ x: Telecharge) {
        let n = Self.taille(partie(x))
        arreter()
        guard n > 200_000 else { effacer(x); changer(x.id) { $0.etat = .erreur; $0.motif = Self.motif(0); $0.octets = 0 }; avancer(); return }
        try? FileManager.default.removeItem(at: fichier(x))
        let ok = (try? FileManager.default.moveItem(at: partie(x), to: fichier(x))) != nil
        if ok { effacer(x) }
        changer(x.id) { $0.etat = ok ? .fini : .erreur; $0.octets = n; $0.total = n; $0.motif = ok ? nil : "Enregistrement impossible" }
        avancer()
    }

    // MARK: appli ouverte

    private func demander(_ x: Telecharge, _ u: URL) {
        let n = Self.taille(partie(x)), suivant = morceaux(x).first { $0.debut > n }?.debut
        tour += 1
        let t = tour
        mesure = (Self.temps, 0)
        // Demander une plage dès le début dit tout de suite si le serveur sait reprendre.
        tache = ecrivain.lancer(requete(u, "\(n)-" + (suivant.map { "\($0 - 1)" } ?? "")), vers: partie(x), depuis: n) { [weak self] e in
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, self.tour == t, let x = self.trouver(x.id) { self.recevoir(e, x, u) } } }
        }
        if tache == nil { echouer(x.id, "Enregistrement impossible") }
    }
    private func recevoir(_ e: Ecrivain.Evenement, _ x: Telecharge, _ u: URL) {
        switch e {
        case .debut(let total, let plage, let depuis):
            if x.total > 0, total > 0, x.total != total, depuis > 0 {
                // Le fichier a changé chez le fournisseur : les deux moitiés n'iraient pas ensemble.
                arreter(); effacer(x); prefere = x.id; changer(x.id) { $0.etat = .attente; $0.octets = 0; $0.total = 0 }; avancer(); return
            }
            // La taille n'est connue qu'ici : mieux vaut le dire maintenant qu'après une heure.
            if total > 0, total - depuis > libre - 300_000_000 {
                echouer(x.id, "Pas assez de place : il faut \(ByteCountFormatter.string(fromByteCount: total - depuis, countStyle: .file))"); if depuis < 5_000_000 { effacer(x); changer(x.id) { $0.octets = 0 } }; return
            }
            if !plage { for m in morceaux(x) { try? FileManager.default.removeItem(at: m.url) } }
            changer(x.id) { $0.total = total > 0 || !plage ? max(0, total) : $0.total; $0.plage = plage; $0.octets = depuis }
        case .avance(let position, let recu):
            essais = 0
            mesure.octets += recu
            let h = Self.temps, dt = h - mesure.depuis
            if let i = liste.firstIndex(where: { $0.id == x.id }) { liste[i].octets = position }
            if dt >= 0.9 { let v = Double(mesure.octets) / dt; vitesse = vitesse.map { $0 * 0.6 + v * 0.4 } ?? v; mesure = (h, 0) }
        case .refus(let code):
            if code == 416 { let n = Self.taille(partie(x)); if n > 0, x.total == 0 || n == x.total { finir(x); return }; effacer(x) }
            // Juste après une lecture, le serveur compte encore l'ancienne connexion.
            insister(x, u, max: [404, 410, 0].contains(code) ? 0 : 4, pause: 4, Self.motif(code))
        case .fin(let erreur):
            tache = nil
            if erreur == .disque { echouer(x.id, "Plus assez de place sur l'iPhone"); return }
            let ecrits = Self.taille(partie(x)), suivant = morceaux(x).first { $0.debut >= ecrits }?.debut
            if complet(x) || (erreur == nil && x.total == 0 && suivant == nil) { finir(x); return }
            // Le trou devant un morceau livré par iOS est comblé.
            if erreur == nil, suivant == ecrits { recoller(x) { x in self.poursuivre(x, u) }; return }
            insister(x, u, max: 8, pause: 2, Self.interrompu)
        }
    }
    private func insister(_ x: Telecharge, _ u: URL, max: Int, pause: Double, _ motif: String) {
        essais += 1; vitesse = nil; tache = nil
        guard essais <= max else { echouer(x.id, motif); return }
        tour += 1
        let t = tour, e = essais
        Task {
            try? await Task.sleep(for: .seconds(min(30, pause * Double(e))))
            guard tour == t, courant == x.id, let x = trouver(x.id) else { return }
            poursuivre(x, u)
        }
    }

    // MARK: appli fermée

    private static func lire(_ n: String) -> (id: String, debut: Int64, fin: Int64)? {
        let p = n.split(separator: "|"); guard p.count >= 3, let a = Int64(p[p.count - 2]), let b = Int64(p[p.count - 1]) else { return nil }
        return (p.dropLast(2).joined(separator: "|"), a, b)
    }
    private func confier(_ x: Telecharge, _ u: URL) {
        func tache(_ plage: String?, _ a: Int64, _ b: Int64) {
            let t = fond.downloadTask(with: requete(u, plage)), n = "\(x.id)|\(a)|\(b)"
            // Le serveur compte encore un moment la connexion que l'appli vient de fermer.
            t.earliestBeginDate = .now.addingTimeInterval(4)
            t.taskDescription = n; attendus[n] = 0; confiees[n] = t; t.resume()
        }
        guard x.plage == true, x.total > 0 else { tache(nil, 0, -1); return }
        var n = Self.taille(partie(x))
        let bornes = morceaux(x).map { ($0.debut, $0.debut + $0.taille) } + [(x.total, x.total)]
        for (a, b) in bornes {
            while n < a { let f = min(a, n + Self.morceau); tache("\(n)-\(f - 1)", n, f - 1); n = f }
            n = max(n, b)
        }
    }
    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData n: Int64, totalBytesWritten fait: Int64, totalBytesExpectedToWrite total: Int64) {
        MainActor.assumeIsolated {
            guard let k = t.taskDescription, confiees[k]?.taskIdentifier == t.taskIdentifier, attendus[k] != nil, let m = Self.lire(k), let i = liste.firstIndex(where: { $0.id == m.id }) else { return }
            attendus[k] = fait; mesure.octets += n
            let h = Self.temps, dt = h - mesure.depuis
            guard dt >= 1 else { return }
            if m.fin < 0, total > 0 { liste[i].total = total }
            liste[i].octets = (m.fin < 0 ? 0 : surDisque(liste[i])) + attendus.values.reduce(0, +)
            vitesse = dt < 5 ? Double(mesure.octets) / dt : nil; mesure = (h, 0)
        }
    }
    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo u: URL) {
        MainActor.assumeIsolated {
            guard let k = t.taskDescription, let m = Self.lire(k), let x = trouver(m.id), x.etat != .fini else { return }
            let code = (t.response as? HTTPURLResponse)?.statusCode ?? 200, n = Self.taille(u)
            attendus[k] = attendus[k].map { _ in 0 }
            // Le fichier provisoire disparaît dès la fin de cet appel. Le premier plan écrit déjà ? Le morceau attend à côté.
            let entier = Ecrivain.plage((t.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range"))?.1 ?? 0
            if m.fin >= 0, code == 206, n == m.fin - m.debut + 1, entier == 0 || entier == x.total {
                try? FileManager.default.removeItem(at: morceau(x, m.debut)); try? FileManager.default.moveItem(at: u, to: morceau(x, m.debut))
            } else if tache == nil, (200..<300).contains(code), code != 206, n > 200_000, x.total <= 0 || m.fin < 0 || n == x.total {
                effacer(x); try? FileManager.default.moveItem(at: u, to: partie(x)); changer(x.id) { $0.total = n }
            }
        }
    }
    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        MainActor.assumeIsolated {
            guard let k = t.taskDescription, let m = Self.lire(k), confiees[k]?.taskIdentifier == t.taskIdentifier, confiees.removeValue(forKey: k) != nil, attendus.removeValue(forKey: k) != nil, courant == m.id, let x = trouver(m.id) else { return }
            changer(x.id) { $0.octets = surDisque(x) }
            guard attendus.isEmpty else { return }
            if x.total > 0, surDisque(x) == x.total, let u = adresse(x) { essaisFond = 0; tour += 1; recoller(x) { x in self.poursuivre(x, u) }; return }
            // Il manque des morceaux : deux nouvelles demandes, puis la suite attend l'ouverture de l'appli.
            essaisFond += 1; courant = nil
            let code = (t.response as? HTTPURLResponse)?.statusCode ?? 0
            if essaisFond > 2 { changer(x.id) { $0.etat = .erreur; $0.motif = e == nil && code >= 400 ? Self.motif(code) : Self.interrompu } } else { prefere = x.id; changer(x.id) { $0.etat = .attente } }
            avancer()
        }
    }
    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) { MainActor.assumeIsolated { Self.finFond?(); Self.finFond = nil } }

    // MARK: compte

    /// Un autre fournisseur : ses numéros de films ne sont pas les mêmes. Les fichiers restent, sans se confondre avec les siens.
    func archiver() {
        if let id = courant { arreter(); changer(id) { $0.etat = .attente } }
        for i in liste.indices where liste[i].film != nil && !liste[i].id.hasPrefix(Telecharge.ancien) { liste[i].id = Telecharge.ancien + String(UUID().uuidString.prefix(8)) + "-" + liste[i].id }
        enregistrer()
    }
    /// Déconnexion : on efface tout sauf les films déjà complets.
    func oublier() {
        arreter()
        fond.getAllTasks { l in for t in l { t.cancel() } }
        for x in liste where x.etat != .fini { effacer(x); try? FileManager.default.removeItem(at: fichier(x)) }
        liste.removeAll { $0.etat != .fini }; enregistrer()
    }
    /// L'abonnement vient d'être connecté, ou le réglage a changé.
    func relancer() { reprendreInterrompus(); avancer() }

    #if targetEnvironment(simulator)
    /// Pour les captures : des téléchargements inventés.
    func simuler(_ l: [Media]) {
        for (i, m) in l.enumerated() where trouver(m.id) == nil {
            guard case .film(let f, let v) = m.contexte else { continue }
            liste.append(Telecharge(id: m.id, titre: m.titre, sousTitre: m.sousTitre, image: m.image, film: f, version: v, fichier: "demo-\(i).mp4", octets: [2_400_000_000, 900_000_000, 0][i % 3], total: 2_400_000_000, etat: [.fini, .encours, .attente][i % 3]))
        }
    }
    #endif
}

/// Écrit au fil de l'eau ce qu'une connexion ordinaire reçoit, hors du fil principal.
final class Ecrivain: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Echec: Sendable { case reseau, disque }
    enum Evenement: Sendable { case debut(total: Int64, plage: Bool, depuis: Int64), avance(Int64, recu: Int64), refus(Int), fin(Echec?) }
    private final class Cible {
        let sortie: FileHandle, rappel: @Sendable (Evenement) -> Void
        var position: Int64, recu: Int64 = 0, dernier = 0.0, refuse = false, plein = false
        init(_ s: FileHandle, _ n: Int64, _ r: @escaping @Sendable (Evenement) -> Void) { sortie = s; position = n; rappel = r }
    }
    private let file = DispatchQueue(label: "io.aura.lecteur.ecriture", qos: .userInitiated)
    private var cibles: [Int: Cible] = [:]
    private var laSession: URLSession!

    func session(_ c: URLSessionConfiguration) -> URLSession {
        let q = OperationQueue(); q.underlyingQueue = file; q.maxConcurrentOperationCount = 1
        laSession = URLSession(configuration: c, delegate: self, delegateQueue: q)
        return laSession
    }
    func lancer(_ r: URLRequest, vers u: URL, depuis n: Int64, _ rappel: @escaping @Sendable (Evenement) -> Void) -> URLSessionDataTask? {
        if !FileManager.default.fileExists(atPath: u.path) { FileManager.default.createFile(atPath: u.path, contents: nil) }
        guard let f = try? FileHandle(forWritingTo: u), (try? f.seekToEnd()) == UInt64(n) else { return nil }
        let t = laSession.dataTask(with: r)
        file.sync { cibles[t.taskIdentifier] = Cible(f, n, rappel) }
        t.resume()
        return t
    }
    /// Au retour, plus rien ne sera écrit par cette tâche.
    func lacher(_ t: URLSessionTask) { file.sync { if let c = cibles.removeValue(forKey: t.taskIdentifier) { try? c.sortie.close() } } }

    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse, completionHandler suite: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let c = cibles[t.taskIdentifier], let h = r as? HTTPURLResponse else { suite(.cancel); return }
        let type = h.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        func refuser(_ n: Int) { c.refuse = true; c.rappel(.refus(n)); suite(.cancel) }
        guard (200..<300).contains(h.statusCode) else { refuser(h.statusCode); return }
        guard !type.hasPrefix("text/"), !type.contains("json") else { refuser(0); return }
        if h.statusCode == 206, c.position > 0, Self.plage(h.value(forHTTPHeaderField: "Content-Range")) == nil { refuser(416); return }
        if h.statusCode == 206, let (debut, total) = Self.plage(h.value(forHTTPHeaderField: "Content-Range")) {
            guard debut == c.position else { refuser(416); return }
            c.rappel(.debut(total: total, plage: true, depuis: c.position))
        } else {
            // Le serveur renvoie tout depuis le début.
            if c.position > 0 { guard (try? c.sortie.truncate(atOffset: 0)) != nil else { refuser(500); return }; c.position = 0 }
            c.rappel(.debut(total: h.expectedContentLength, plage: false, depuis: 0))
        }
        suite(.allow)
    }
    /// « bytes 100-999/1000 » donne 100 et 1000.
    static func plage(_ e: String?) -> (Int64, Int64)? {
        guard let e, let b = e.lowercased().range(of: "bytes ") else { return nil }
        let p = e[b.upperBound...].split(whereSeparator: { $0 == "-" || $0 == "/" })
        guard let a = p.first.flatMap({ Int64($0) }) else { return nil }
        return (a, p.count > 2 ? Int64(p[2]) ?? 0 : 0)
    }
    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
        guard let c = cibles[t.taskIdentifier], !c.plein else { return }
        do { try c.sortie.write(contentsOf: d) } catch { c.plein = true; t.cancel(); return }
        c.position += Int64(d.count); c.recu += Int64(d.count)
        let h = ProcessInfo.processInfo.systemUptime
        if h - c.dernier >= 0.5 { c.rappel(.avance(c.position, recu: c.recu)); c.dernier = h; c.recu = 0 }
    }
    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        guard let c = cibles.removeValue(forKey: t.taskIdentifier) else { return }
        // Une écriture ratée laisse parfois un bout du dernier paquet : on revient au dernier octet sûr.
        if c.plein { try? c.sortie.truncate(atOffset: UInt64(c.position)) }
        try? c.sortie.close()
        if !c.refuse { c.rappel(.fin(c.plein ? .disque : e == nil ? nil : .reseau)) }
    }
}
