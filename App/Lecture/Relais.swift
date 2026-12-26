import AVFoundation
import Foundation
import Network

/// Petit serveur sur l'iPhone, réservé au Chromecast : il va chercher la vidéo chez le fournisseur et la lui repasse
/// avec les autorisations attendues. Il n'accepte que les adresses portant un jeton tiré au hasard à chaque diffusion.
final class Relais: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file = DispatchQueue(label: "io.aura.lecteur.relais")
    private var ecoute: NWListener?
    private var jeton = ""
    private var guichet = Guichet()
    private var clients: [Int: Client] = [:]
    /// Demandes qui attendent que le fournisseur libère la connexion d'avant.
    private var enPause: [ObjectIdentifier: Client] = [:]
    private var fichiers: [ObjectIdentifier: NWConnection] = [:]
    private var session: URLSession!
    private var decoupage: Decoupage?
    private var sousTitres: Data?
    /// Lire et convertir un morceau prend un instant : jamais sur la file du réseau.
    private let atelier = DispatchQueue(label: "io.aura.lecteur.atelier", qos: .userInitiated)

    init(configuration: URLSessionConfiguration = .ephemeral) {
        super.init()
        configuration.timeoutIntervalForRequest = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 6
        let q = OperationQueue(); q.underlyingQueue = file; q.maxConcurrentOperationCount = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: q)
    }

    /// Démarre et rend l'adresse que la télé doit ouvrir.
    func servir(_ url: URL, hote: String) async -> URL? {
        guard let port = await demarrer() else { return nil }
        guard url.isFileURL || url.scheme?.hasPrefix("http") == true else { return nil }
        let c = file.sync { Manifeste.chemin(jeton, guichet.numero(url), url) }
        return URL(string: "http://\(hote):\(port)" + c)
    }
    /// Un MKV téléchargé, présenté en morceaux ; nil si ce fichier ne s'y prête pas.
    func decouper(_ url: URL, francais: Bool, ajout: String?, hote: String) async -> URL? {
        guard let port = await demarrer() else { return nil }
        let d = await withCheckedContinuation { (s: CheckedContinuation<Decoupage?, Never>) in
            atelier.async {
                let d = Matroska(url).flatMap { Decoupage($0, francais: francais, conversion: SonTele.conversion) }
                d?.ajout = ajout
                // Le premier morceau de chaque son est essayé tout de suite : mieux vaut changer de méthode ici que devant une télé muette.
                // Et si la télé ne pouvait pas avancer dans ces morceaux, le fichier tel quel reste préférable quand son son est courant.
                s.resume(returning: d.flatMap { $0.pret && ($0.reprises || !$0.sonsCourants) ? $0 : nil })
            }
        }
        guard let d else { return nil }
        let j = file.sync { decoupage = d; return jeton }
        return URL(string: "http://\(hote):\(port)/\(j)/d/film.m3u8")
    }
    /// Des sous-titres ajoutés dans Aura, à côté d'un film.
    func poser(_ vtt: String, hote: String) async -> URL? {
        guard let port = await demarrer() else { return nil }
        let j = file.sync { sousTitres = Data(vtt.utf8); return jeton }
        return URL(string: "http://\(hote):\(port)/\(j)/s/sous.vtt")
    }
    private func demarrer() async -> UInt16? {
        await withCheckedContinuation { suite in
            file.async {
                if let p = self.ecoute?.port?.rawValue, self.ecoute?.state == .ready { suite.resume(returning: p); return }
                self.ecoute?.cancel()
                let reseau = NWParameters.tcp; reseau.prohibitedInterfaceTypes = [.cellular]
                guard let e = try? NWListener(using: reseau) else { suite.resume(returning: nil); return }
                self.jeton = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
                self.guichet = Guichet()
                self.ecoute = e
                var rendu = false
                e.stateUpdateHandler = { s in
                    guard !rendu else { return }
                    switch s {
                    case .ready: rendu = true; suite.resume(returning: e.port?.rawValue)
                    case .failed, .cancelled: rendu = true; suite.resume(returning: nil)
                    default: break
                    }
                }
                // Une écoute qui n'aboutit pas (réseau local refusé) ne doit pas bloquer la diffusion.
                self.file.asyncAfter(deadline: .now() + 4) { if !rendu { rendu = true; e.cancel(); suite.resume(returning: nil) } }
                e.newConnectionHandler = { [weak self] c in self?.accueillir(c) }
                e.start(queue: self.file)
            }
        }
    }
    func arreter() {
        file.async {
            self.ecoute?.cancel(); self.ecoute = nil; self.jeton = ""; self.guichet = Guichet(); self.decoupage = nil; self.sousTitres = nil
            self.toutLacher()
            for c in self.fichiers.values { c.cancel() }
            self.fichiers = [:]
        }
    }

    private final class Client {
        let lien: NWConnection
        let requete: URLRequest
        var essais = 0
        var vivant = true
        var tache: URLSessionDataTask?
        var tampon = Data()
        var liste = false
        var url: URL
        var origine: URL
        var enAttente = 0
        var suspendue = false
        init(_ l: NWConnection, _ u: URL, _ r: URLRequest) { lien = l; url = u; origine = u; requete = r }
    }

    private func accueillir(_ c: NWConnection) { guard c.voisin else { c.cancel(); return }; c.start(queue: file); lireRequete(c, Data()) }
    private func lireRequete(_ c: NWConnection, _ deja: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] d, _, fini, erreur in
            guard let self else { c.cancel(); return }
            let tout = deja + (d ?? Data())
            if let r = tout.range(of: Data("\r\n\r\n".utf8)) { self.traiter(c, String(decoding: tout[..<r.lowerBound], as: UTF8.self)) }
            else if fini || erreur != nil || tout.count > 32_768 { c.cancel() }
            else { self.lireRequete(c, tout) }
        }
    }
    private func traiter(_ c: NWConnection, _ requete: String) {
        let lignes = requete.components(separatedBy: "\r\n"), mots = (lignes.first ?? "").split(separator: " ").map(String.init)
        guard mots.count >= 2 else { c.cancel(); return }
        if mots[0] == "OPTIONS" { repondre(c, 204, ["Content-Length": "0"]); return }
        let p = mots[1].split(separator: "/").map(String.init)
        if ["GET", "HEAD"].contains(mots[0]), p.count == 3, !jeton.isEmpty, p[0] == jeton, p[1] == "d" || p[1] == "s" { servirMorceau(c, p[1] == "d", p[2], tete: mots[0] == "HEAD"); return }
        guard ["GET", "HEAD"].contains(mots[0]), p.count >= 2, !jeton.isEmpty, p[0] == jeton, let url = guichet.adresse(p[1]) else { repondre(c, 404, ["Content-Length": "0"]); return }
        if url.isFileURL { servirFichier(c, url, tete: mots[0] == "HEAD", bornes: lignes.first { $0.lowercased().hasPrefix("range:") }); return }
        var r = URLRequest(url: url)
        r.httpMethod = mots[0]
        for l in lignes.dropFirst() where l.lowercased().hasPrefix("range:") { r.setValue(l.dropFirst(6).trimmingCharacters(in: .whitespaces), forHTTPHeaderField: "Range") }
        r.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        // Un film se lit par une seule connexion : quand la télé en ouvre une autre ailleurs dans le fichier, l'ancienne doit céder la place.
        var remplace = false
        if mots[0] == "GET", !["m3u8", "ts", "m4s", "aac", "vtt", "key"].contains(url.pathExtension.lowercased()) {
            for a in Array(clients.values) + Array(enPause.values) where a.origine == url && !a.liste { remplace = remplace || a.tache != nil; lacher(a) }
        }
        let k = Client(c, url, r)
        // La télé a raccroché : on libère aussitôt la connexion au fournisseur.
        c.stateUpdateHandler = { [weak self, weak k] s in
            switch s { case .failed, .cancelled: if let k { self?.lacher(k) }; default: break }
        }
        if remplace { patienter(k, 0.6) } else { demander(k) }
    }
    private func lacher(_ k: Client) {
        k.vivant = false; enPause[ObjectIdentifier(k)] = nil
        if let t = k.tache { t.cancel(); clients[t.taskIdentifier] = nil; k.tache = nil }
        if k.lien.state != .cancelled { k.lien.cancel() }
    }
    private func toutLacher() {
        for k in Array(clients.values) + Array(enPause.values) { lacher(k) }
        clients = [:]; enPause = [:]
        for c in fichiers.values { c.cancel() }
        fichiers = [:]
    }
    private func patienter(_ k: Client, _ s: Double) {
        enPause[ObjectIdentifier(k)] = k
        file.asyncAfter(deadline: .now() + s) { [weak self] in if let self, self.enPause.removeValue(forKey: ObjectIdentifier(k)) != nil, k.vivant { self.demander(k) } }
    }
    private func demander(_ k: Client) {
        let t = session.dataTask(with: k.requete)
        k.tache = t; clients[t.taskIdentifier] = k
        t.resume()
    }
    /// L'abonnement compte encore la connexion d'avant, ou le serveur est débordé : la télé, elle, abandonnerait au premier refus.
    private static func passager(_ code: Int) -> Bool { [401, 403, 429, 458].contains(code) || (500..<600).contains(code) }
    private var recus = 0
    /// Octets arrivés du fournisseur depuis le début de la diffusion.
    var avance: Int { file.sync { recus } }
    /// Vrai si l'iPhone a de l'avance que la télé n'a pas encore prise : c'est alors le Wi-Fi entre les deux qui traîne.
    var enAvance: Bool { file.sync { !fichiers.isEmpty || clients.values.contains { $0.enAttente > 2_000_000 } } }
    /// Une nouvelle tentative ne doit pas trouver la précédente encore branchée au fournisseur.
    func couper() { file.async { self.toutLacher() } }
    private func servirMorceau(_ c: NWConnection, _ film: Bool, _ nom: String, tete seule: Bool) {
        let d = decoupage, s = sousTitres, n = ObjectIdentifier(c)
        fichiers[n] = c
        c.stateUpdateHandler = { [weak self] e in switch e { case .failed, .cancelled: self?.fichiers[n] = nil; default: break } }
        atelier.async { [weak self] in
            // Après une avance rapide, la télé a déjà raccroché sur les morceaux d'avant.
            guard let self, self.file.sync(execute: { self.fichiers[n] != nil }) else { return }
            let r = film ? d?.reponse(nom) : s.map { ("text/vtt", $0) }
            self.file.async {
                guard self.fichiers[n] != nil else { c.cancel(); return }
                guard let r else { self.repondre(c, 404, ["Content-Length": "0"]); return }
                self.recus += r.1.count
                self.repondre(c, 200, ["Content-Type": r.0, "Cache-Control": "no-store", "Content-Length": "\(r.1.count)"], seule ? Data() : r.1)
            }
        }
    }
    /// Un film téléchargé, lu par petits morceaux au rythme de la télé.
    private func servirFichier(_ c: NWConnection, _ u: URL, tete seule: Bool, bornes ligne: String?) {
        guard let f = try? FileHandle(forReadingFrom: u), let fin = try? f.seekToEnd(), fin > 0 else { repondre(c, 404, ["Content-Length": "0"]); return }
        let total = Int(fin), b = ligne.flatMap { ServeurLocal.bornes($0, total) }
        if ligne != nil, b == nil { repondre(c, 416, ["Content-Length": "0", "Content-Range": "bytes */\(total)"]); return }
        let zone = b ?? 0..<total
        var e = ["Content-Type": Self.type(nil, u), "Content-Length": "\(zone.count)", "Accept-Ranges": "bytes"]
        if b != nil { e["Content-Range"] = "bytes \(zone.lowerBound)-\(zone.upperBound - 1)/\(total)" }
        let t = tete(b == nil ? 200 : 206, e)
        guard !seule else { c.send(content: t, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() }); return }
        let n = ObjectIdentifier(c)
        fichiers[n] = c
        c.stateUpdateHandler = { [weak self] s in switch s { case .failed, .cancelled: self?.fichiers[n] = nil; default: break } }
        try? f.seek(toOffset: UInt64(zone.lowerBound))
        c.send(content: t, completion: .contentProcessed { [weak self] x in if x == nil { self?.suite(c, f, zone.count) } else { c.cancel() } })
    }
    private func suite(_ c: NWConnection, _ f: FileHandle, _ reste: Int) {
        guard reste > 0 else { c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() }); return }
        guard let d = try? f.read(upToCount: min(reste, 1_000_000)), !d.isEmpty else { c.cancel(); return }
        recus += d.count
        c.send(content: d, completion: .contentProcessed { [weak self] x in if x == nil { self?.suite(c, f, reste - d.count) } else { c.cancel() } })
    }
    private static let mots = [200: "OK", 204: "No Content", 206: "Partial Content", 404: "Not Found", 416: "Range Not Satisfiable", 502: "Bad Gateway"]
    private func tete(_ code: Int, _ plus: [String: String]) -> Data {
        var t = "HTTP/1.1 \(code) \(Self.mots[code] ?? "Status")\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Headers: *\r\nAccess-Control-Allow-Methods: GET, HEAD, OPTIONS\r\nAccess-Control-Expose-Headers: *\r\nConnection: close\r\n"
        for (k, v) in plus { t += "\(k): \(v)\r\n" }
        return Data((t + "\r\n").utf8)
    }
    private func repondre(_ c: NWConnection, _ code: Int, _ plus: [String: String], _ corps: Data = Data()) {
        // Deux envois : un morceau de film 4K n'est pas recopié en mémoire.
        if !corps.isEmpty { c.send(content: tete(code, plus), completion: .contentProcessed { _ in }) }
        c.send(content: corps.isEmpty ? tete(code, plus) : corps, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: réponse du fournisseur

    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive r: URLResponse, completionHandler suite: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let k = clients[t.taskIdentifier], let h = r as? HTTPURLResponse else { suite(.cancel); return }
        if Self.passager(h.statusCode), k.essais < 3 {
            k.essais += 1; clients[t.taskIdentifier] = nil; k.tache = nil; suite(.cancel)
            patienter(k, 0.8 * Double(k.essais))
            return
        }
        k.url = h.url ?? k.url
        let type = h.value(forHTTPHeaderField: "Content-Type")
        k.liste = (200..<300).contains(h.statusCode) && (Manifeste.estListe(type: type, url: k.url) || k.origine.pathExtension.lowercased() == "m3u8")
        if !k.liste {
            var e = ["Content-Type": Self.type(type, k.url)]
            for n in ["Content-Length", "Content-Range", "Accept-Ranges"] { if let v = h.value(forHTTPHeaderField: n) { e[n] = v } }
            envoyer(k, tete(h.statusCode, e))
        }
        suite(.allow)
    }
    /// Beaucoup de serveurs annoncent « octet-stream », que le Chromecast refuse.
    static func type(_ annonce: String?, _ url: URL) -> String {
        if let a = annonce?.lowercased(), a.hasPrefix("video/") || a.hasPrefix("audio/") || a.hasPrefix("text/vtt") { return a }
        return switch url.pathExtension.lowercased() { case "ts": "video/mp2t"; case "mp4", "m4s", "m4v", "mov": "video/mp4"; case "mkv": "video/x-matroska"; case "webm": "video/webm"; case "aac": "audio/aac"; case "vtt": "text/vtt"; default: annonce ?? "application/octet-stream" }
    }
    private func envoyer(_ k: Client, _ d: Data) {
        k.enAttente += d.count
        // La télé lit moins vite que le serveur n'envoie : on freine au-delà de 24 Mo pour ne pas remplir la mémoire. Cette avance absorbe les trous du réseau.
        if k.enAttente > 24_000_000, !k.suspendue { k.suspendue = true; k.tache?.suspend() }
        k.lien.send(content: d, completion: .contentProcessed { [weak k] _ in
            guard let k else { return }
            k.enAttente -= d.count
            if k.suspendue, k.enAttente < 12_000_000 { k.suspendue = false; k.tache?.resume() }
        })
    }
    func urlSession(_ s: URLSession, dataTask t: URLSessionDataTask, didReceive d: Data) {
        guard let k = clients[t.taskIdentifier] else { return }
        recus += d.count
        guard k.liste else { envoyer(k, d); return }
        k.tampon.append(d)
        // Un serveur qui renvoie le film entier à la place d'une liste remplirait la mémoire de l'iPhone.
        if !Manifeste.commence(k.tampon) || k.tampon.count > 8_000_000 { clients[t.taskIdentifier] = nil; t.cancel(); repondre(k.lien, 502, ["Content-Length": "0"]) }
    }
    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        guard let k = clients.removeValue(forKey: t.taskIdentifier) else { return }
        if k.liste, e == nil {
            let texte = String(decoding: k.tampon, as: UTF8.self)
            let corps = Data(Manifeste.recrire(texte, base: k.url) { $0.scheme?.hasPrefix("http") == true ? Manifeste.chemin(jeton, guichet.numero($0), $0) : "" }.utf8)
            repondre(k.lien, 200, ["Content-Type": "application/x-mpegURL", "Cache-Control": "no-store", "Content-Length": "\(corps.count)"], corps)
        } else if t.response == nil || k.liste { repondre(k.lien, 502, ["Content-Length": "0"]) }
        else { k.lien.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in k.lien.cancel() }) }
    }

    /// Adresse de l'iPhone sur le Wi-Fi, ou sur son propre partage de connexion quand la télé y est branchée.
    static func adresseWifi() -> String? {
        var tete: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&tete) == 0 else { return nil }
        defer { freeifaddrs(tete) }
        var p = tete, trouve: String?, partage: String?
        while let i = p {
            defer { p = i.pointee.ifa_next }
            guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), case let nom = String(cString: i.pointee.ifa_name), nom == "en0" || nom.hasPrefix("bridge") else { continue }
            var h = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a, socklen_t(a.pointee.sa_len), &h, socklen_t(h.count), nil, 0, NI_NUMERICHOST) == 0 { if nom == "en0" { trouve = String(cString: h) } else { partage = String(cString: h) } }
        }
        return trouve ?? partage
    }
}

extension NWConnection {
    var ipv6: Bool { if case .hostPort(.ipv6, _) = endpoint { true } else { false } }
    /// L'autre bout est un appareil du réseau local, pas une adresse d'internet.
    var voisin: Bool { if case .hostPort(let h, _) = endpoint { Voisinage.admet("\(h)") } else { false } }
}

/// Un silence joué en boucle : iOS laisse alors l'appli relayer la vidéo quand l'écran s'éteint.
@MainActor final class Veilleuse {
    private var player: AVAudioPlayer?
    func allumer() {
        guard player == nil else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(data: Self.silence)
        player?.numberOfLoops = -1; player?.volume = 0.01; player?.play()
    }
    func eteindre() { player?.stop(); player = nil }
    /// Une autre appli ou iOS a pu couper le silence : sans lui, tout s'endort dès qu'on quitte Aura.
    func verifier() { if let p = player, !p.isPlaying { eteindre(); allumer() } }
    /// Une seconde de silence au format WAV, 8 kHz mono.
    static let silence: Data = {
        var d = Data()
        func e<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(Data("RIFF".utf8)); e(UInt32(36 + 16_000)); d.append(Data("WAVEfmt ".utf8)); e(UInt32(16)); e(UInt16(1)); e(UInt16(1)); e(UInt32(8000)); e(UInt32(16_000)); e(UInt16(2)); e(UInt16(16))
        d.append(Data("data".utf8)); e(UInt32(16_000)); d.append(Data(count: 16_000))
        return d
    }()
}
