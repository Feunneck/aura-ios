import Foundation
import Observation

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
    var ajout = Date.now
    var avancement: Double { etat == .fini ? 1 : total > 0 ? min(1, Double(octets) / Double(total)) : 0 }
    var oeuvre: Oeuvre? { film.map(Oeuvre.film) ?? serie.map(Oeuvre.serie) }
}

/// File de téléchargements : un seul à la fois, et jamais pendant une lecture, car l'abonnement n'accepte souvent qu'une connexion.
@MainActor @Observable
final class Telechargements: NSObject, URLSessionDownloadDelegate {
    private(set) var liste: [Telecharge] = [] { didSet { let k = Set(liste.map(\.id)); if k != cles { cles = k } } }
    /// Ce qui est dans la liste, sans la progression : un écran qui la lit ne se redessine pas à chaque mégaoctet.
    private(set) var cles: Set<String> = []
    var wifiSeul: Bool { didSet { UserDefaults.standard.set(wifiSeul, forKey: "telechargements.wifi") } }
    /// Une lecture par internet est en cours : la file attend.
    private(set) var bloque = false
    @ObservationIgnored var adresse: (Telecharge) -> URL? = { _ in nil }
    @ObservationIgnored private var tache: URLSessionDownloadTask?
    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private var pret = false
    @ObservationIgnored static var finFond: (() -> Void)?
    static let nomSession = "io.aura.lecteur.telechargements"
    @ObservationIgnored private let dossier: URL

    init(dossier: URL = URL.applicationSupportDirectory.appending(path: "Telechargements"), configuration: URLSessionConfiguration? = nil) {
        self.dossier = dossier
        wifiSeul = UserDefaults.standard.object(forKey: "telechargements.wifi") as? Bool ?? true
        super.init()
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        // Un film se retélécharge : inutile de l'envoyer dans la sauvegarde iCloud de l'iPhone.
        var d = dossier, v = URLResourceValues(); v.isExcludedFromBackup = true; try? d.setResourceValues(v)
        if let x = try? Data(contentsOf: index), let l = try? JSONDecoder().decode([Telecharge].self, from: x) { liste = l ; cles = Set(l.map(\.id)) }
        let c = configuration ?? .background(withIdentifier: Self.nomSession)
        c.isDiscretionary = false; c.sessionSendsLaunchEvents = true; c.httpMaximumConnectionsPerHost = 1
        c.httpAdditionalHeaders = ["User-Agent": "Aura/0.5 (iPhone)"]
        session = URLSession(configuration: c, delegate: self, delegateQueue: .main)
        session.getAllTasks { l in
            let t = l.compactMap { $0 as? URLSessionDownloadTask }.first { $0.state == .running || $0.state == .suspended }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.retrouver(t) } }
        }
    }
    private var index: URL { dossier.appending(path: "liste.json") }
    private func fichier(_ t: Telecharge) -> URL { dossier.appending(path: t.fichier) }
    private func reprise(_ t: Telecharge) -> URL { dossier.appending(path: t.fichier + ".reprise") }
    private func enregistrer() { if let d = try? JSONEncoder().encode(liste) { try? d.write(to: index, options: .atomic) } }
    private func changer(_ id: String, _ f: (inout Telecharge) -> Void) { if let i = liste.firstIndex(where: { $0.id == id }) { f(&liste[i]); enregistrer() } }

    /// L'appli relancée retrouve le téléchargement qui continuait sans elle.
    private func retrouver(_ t: URLSessionDownloadTask?) {
        tache = t
        if bloque, let id = t?.taskDescription { changer(id) { $0.etat = .attente }; couper() }
        for x in liste where x.etat == .encours && x.id != t?.taskDescription { changer(x.id) { $0.etat = .attente } }
        for x in liste where x.etat == .fini && !FileManager.default.fileExists(atPath: fichier(x).path) { changer(x.id) { $0.etat = .erreur; $0.motif = "Fichier disparu" } }
        // Laisse arriver les fins de tâches de la session précédente avant de relancer la file.
        Task { try? await Task.sleep(for: .milliseconds(600)); self.pret = true; self.avancer() }
    }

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
        liste.append(t); enregistrer(); avancer()
    }
    func retirer(_ id: String) {
        guard let t = trouver(id) else { return }
        if tache?.taskDescription == id { tache?.cancel(); tache = nil }
        try? FileManager.default.removeItem(at: fichier(t)); try? FileManager.default.removeItem(at: reprise(t))
        liste.removeAll { $0.id == id }; enregistrer(); avancer()
    }
    func basculer(_ id: String) {
        guard let t = trouver(id) else { return }
        switch t.etat {
        case .encours: changer(id) { $0.etat = .pause }; couper(); return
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
        guard tache != nil, let id = tache?.taskDescription else { return false }
        changer(id) { $0.etat = .attente }
        couper()
        return true
    }
    private func couper() {
        guard let t = tache, let x = t.taskDescription.flatMap(trouver) else { return }
        let u = reprise(x)
        tache = nil
        t.cancel { d in if let d { try? d.write(to: u) }; DispatchQueue.main.async { MainActor.assumeIsolated { self.avancer() } } }
    }

    // MARK: la file

    private func avancer() {
        guard pret, !bloque, tache == nil, let x = liste.first(where: { $0.etat == .attente }) else { return }
        guard let u = adresse(x) else { return }
        let libre = (try? dossier.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        guard libre > max(500_000_000, x.total - x.octets + 300_000_000) else { changer(x.id) { $0.etat = .erreur; $0.motif = "Plus assez de place sur l'iPhone" }; return }
        let t: URLSessionDownloadTask
        if let d = try? Data(contentsOf: reprise(x)) { t = session.downloadTask(withResumeData: d); try? FileManager.default.removeItem(at: reprise(x)) }
        else {
            var r = URLRequest(url: u)
            r.allowsCellularAccess = !wifiSeul; r.allowsExpensiveNetworkAccess = !wifiSeul
            t = session.downloadTask(with: r)
        }
        t.taskDescription = x.id
        tache = t
        changer(x.id) { $0.etat = .encours; $0.motif = nil }
        t.resume()
    }
    /// Un autre fournisseur : ses numéros de films ne sont pas les mêmes. Les fichiers restent, sans se confondre avec les siens.
    func archiver() {
        for i in liste.indices where liste[i].film != nil && !liste[i].id.hasPrefix(Telecharge.ancien) { liste[i].id = Telecharge.ancien + String(UUID().uuidString.prefix(8)) + "-" + liste[i].id }
        enregistrer()
    }
    /// Déconnexion : ce qui est inachevé garde l'adresse du serveur, identifiants compris. On efface tout sauf les films déjà complets.
    func oublier() {
        tache = nil
        let restes = liste.filter { $0.etat != .fini }
        liste.removeAll { $0.etat != .fini }; enregistrer()
        session.getAllTasks { l in l.forEach { $0.cancel() } }
        for x in restes { try? FileManager.default.removeItem(at: fichier(x)) }
        for u in (try? FileManager.default.contentsOfDirectory(at: dossier, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "reprise" { try? FileManager.default.removeItem(at: u) }
    }
    /// L'abonnement vient d'être connecté, ou le réglage a changé.
    func relancer() { avancer() }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData n: Int64, totalBytesWritten fait: Int64, totalBytesExpectedToWrite total: Int64) {
        MainActor.assumeIsolated {
            guard let id = t.taskDescription, let i = liste.firstIndex(where: { $0.id == id }), tache == nil || t.taskIdentifier == tache?.taskIdentifier else { return }
            // Un écran n'a pas besoin de cent mises à jour par seconde.
            if fait - liste[i].octets > max(1_000_000, total / 200) || fait == total || liste[i].total != max(0, total) { liste[i].octets = fait; liste[i].total = max(0, total) }
        }
    }
    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo u: URL) {
        MainActor.assumeIsolated {
            guard let id = t.taskDescription, let x = trouver(id) else { return }
            let code = (t.response as? HTTPURLResponse)?.statusCode ?? 200
            let taille = ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.int64Value ?? 0
            guard (200..<300).contains(code), taille > 200_000 else {
                changer(id) { $0.etat = .erreur; $0.motif = code == 403 || code == 401 ? "Accès refusé : abonnement déjà utilisé ?" : "Le serveur n'a pas envoyé la vidéo" }
                return
            }
            // Le fichier provisoire disparaît dès la fin de cet appel.
            let f = fichier(x)
            try? FileManager.default.removeItem(at: f)
            let ok = (try? FileManager.default.moveItem(at: u, to: f)) != nil
            changer(id) { $0.etat = ok ? .fini : .erreur; $0.octets = taille; $0.total = taille; $0.motif = ok ? nil : "Enregistrement impossible" }
        }
    }
    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        MainActor.assumeIsolated {
            // Appli fermée de force : iOS rend au lancement suivant ce qui était déjà reçu.
            if tache == nil, let x = t.taskDescription.flatMap(trouver), x.etat != .fini, x.etat != .pause, let d = (e as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { try? d.write(to: reprise(x)) }
            guard t.taskIdentifier == tache?.taskIdentifier else { return }
            if let id = t.taskDescription, let x = trouver(id), let e = e as NSError?, x.etat == .encours {
                if let d = e.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { try? d.write(to: reprise(x)) }
                changer(id) { $0.etat = .erreur; $0.motif = e.code == NSURLErrorNotConnectedToInternet ? "Pas de connexion" : "Téléchargement interrompu" }
            }
            tache = nil; avancer()
        }
    }
    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) { MainActor.assumeIsolated { Self.finFond?(); Self.finFond = nil } }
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
