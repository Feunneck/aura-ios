import AVFoundation
import XCTest
@testable import Aura

/// Un faux fournisseur, pour vérifier le relais de bout en bout sans réseau.
final class FauxServeur: URLProtocol {
    nonisolated(unsafe) static var entetes: [String: String] = [:]
    /// Refus à donner avant de répondre, comme un abonnement encore occupé.
    nonisolated(unsafe) static var refus: [String: Int] = [:]
    nonisolated(unsafe) static var reponses: [String: (Int, String, Data)] = [:]
    override class func canInit(with r: URLRequest) -> Bool { ["origine.test", "faux.test"].contains(r.url?.host) }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func startLoading() {
        let u = request.url!
        if let n = Self.refus[u.path], n > 0 {
            Self.refus[u.path] = n - 1
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: u, statusCode: 403, httpVersion: "HTTP/1.1", headerFields: [:])!, cacheStoragePolicy: .notAllowed); client?.urlProtocolDidFinishLoading(self); return
        }
        var code = 200, h = ["Content-Type": "application/octet-stream"], d = Data()
        if u.host == "faux.test" { let r = Self.reponses[u.path] ?? (404, "text/plain", Data()); code = r.0; h["Content-Type"] = r.1; h["Content-Length"] = "\(r.2.count)"; d = r.2 }
        else { switch u.path {
        case "/live/1.m3u8": h["Content-Type"] = "application/x-mpegURL"; d = Data("#EXTM3U\n#EXTINF:6,\nseg.ts?x=1\n".utf8)
        case "/piege.m3u8": d = Data(repeating: 0x47, count: 200_000)
        case "/live/seg.ts": d = Data(repeating: 7, count: 3_000_000)
        case "/film.mp4": Self.entetes = request.allHTTPHeaderFields ?? [:]; code = 206; h["Content-Range"] = "bytes 5-9/100"; h["Content-Length"] = "5"; d = Data("56789".utf8)
        default: code = 404
        } }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: u, statusCode: code, httpVersion: "HTTP/1.1", headerFields: h)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: d); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class AuraTests: XCTestCase {
    func testRelais() async throws {
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [FauxServeur.self]
        let r = Relais(configuration: c); defer { r.arreter() }
        let servie = await r.servir(URL(string: "http://origine.test/live/1.m3u8")!, hote: "127.0.0.1")
        let u = try XCTUnwrap(servie)
        let (d, rep) = try await URLSession.shared.data(from: u)
        let h = rep as! HTTPURLResponse
        XCTAssertEqual(h.statusCode, 200); XCTAssertEqual(h.value(forHTTPHeaderField: "Access-Control-Allow-Origin"), "*"); XCTAssertEqual(h.value(forHTTPHeaderField: "Content-Type"), "application/x-mpegURL")
        let ligne = try XCTUnwrap(String(decoding: d, as: UTF8.self).split(separator: "\n").last.map(String.init))
        XCTAssertFalse(ligne.contains("origine.test")); XCTAssertFalse(u.absoluteString.contains(Data("http://origine".utf8).base64EncodedString().prefix(12)))
        let (seg, rs) = try await URLSession.shared.data(from: URL(string: ligne, relativeTo: u)!)
        XCTAssertEqual(seg.count, 3_000_000); XCTAssertEqual((rs as! HTTPURLResponse).value(forHTTPHeaderField: "Content-Type"), "video/mp2t")

        let film = await r.servir(URL(string: "http://origine.test/film.mp4")!, hote: "127.0.0.1")
        var q = URLRequest(url: try XCTUnwrap(film)); q.setValue("bytes=5-9", forHTTPHeaderField: "Range")
        let (m, rm) = try await URLSession.shared.data(for: q)
        XCTAssertEqual(String(decoding: m, as: UTF8.self), "56789"); XCTAssertEqual((rm as! HTTPURLResponse).statusCode, 206); XCTAssertEqual(FauxServeur.entetes["Range"], "bytes=5-9")

        // L'abonnement est encore occupé : le relais insiste, la télé ne voit rien.
        FauxServeur.refus["/film.mp4"] = 2
        let (m2, r2) = try await URLSession.shared.data(for: q)
        XCTAssertEqual(String(decoding: m2, as: UTF8.self), "56789"); XCTAssertEqual((r2 as! HTTPURLResponse).statusCode, 206); XCTAssertEqual(r.avance > 3_000_000, true)

        // Un serveur qui renvoie de la vidéo à la place d'une liste : refus immédiat, rien n'est gardé.
        let piege = await r.servir(URL(string: "http://origine.test/piege.m3u8")!, hote: "127.0.0.1")
        let (_, rp) = try await URLSession.shared.data(from: XCTUnwrap(piege))
        XCTAssertEqual((rp as! HTTPURLResponse).statusCode, 502)

        // Sans le jeton, rien ne sort.
        var p = URLComponents(url: u, resolvingAgainstBaseURL: false)!; p.path = "/devine/" + u.pathComponents[2] + "/flux.m3u8"
        let (_, refus) = try await URLSession.shared.data(from: p.url!)
        XCTAssertEqual((refus as! HTTPURLResponse).statusCode, 404)
        // Avec le jeton, seules les adresses du flux en cours sont ouvertes.
        p.path = "/" + u.pathComponents[1] + "/" + Data("http://ailleurs.test/".utf8).base64EncodedString() + "/flux.ts"
        let (_, autre) = try await URLSession.shared.data(from: p.url!)
        XCTAssertEqual((autre as! HTTPURLResponse).statusCode, 404)
    }

    @MainActor func testMagasin() async throws {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        let m = Magasin(reglages: d); await m.ouvrirDemo()
        XCTAssertEqual(m.vitrine.nbPostes, 15); XCTAssertEqual(m.postesFavoris.count, 3)
        let p = m.vitrine.direct[0].elements
        m.basculerFavori(p[1]); m.deplacerFavoris(IndexSet(integer: 3), 0)
        XCTAssertEqual(m.postesFavoris.first?.id, p[1].id)
        m.noterVue(p[3]); m.noterVue(p[2]); m.noterVue(p[3]); XCTAssertEqual(m.postesRecents.map(\.id), [p[3].id, p[2].id])
        XCTAssertEqual(m.media(p[0], variante: 9003).flux.first?.chaine, 9003)
        XCTAssertEqual(m.media(p[0]).flux.first?.chaine, 9002); m.choisir(p[0].variantes.first { $0.poids == 4 }, p[0]); XCTAssertEqual(m.media(p[0]).flux.first?.chaine, 9003); m.choisir(nil, p[0])

        let f = m.vitrine.filmsRecents[0], media = m.media(f)
        m.noter(media, 10, 6000); XCTAssertNil(m.reprise(film: f))
        m.noter(media, 600, 6000); XCTAssertEqual(m.reprise(film: f)?.position, 600)
        let s = m.vitrine.seriesRecentes[0], e = try await m.details(.serie(s)).episodes
        m.noter(m.media(s, e[0], e), 900, 3000)
        XCTAssertEqual(m.enCours.map(\.titre), [s.titre, f.titre]); XCTAssertEqual(m.media(s, e[0], e).suivant?.id, e[1].id)
        m.marquerVu(Array(e.prefix(3)), s, true); XCTAssertEqual(m.derniere(serie: s)?.episode?.numero, 3); m.marquerVu(Array(e.prefix(3)), s, false); m.noter(m.media(s, e[0], e), 900, 3000)
        // Épisode fini : le suivant est proposé, puis disparaît avec la série quand on la retire.
        m.noter(m.media(s, e[0], e), 2990, 3000); XCTAssertEqual(m.enCours.first { $0.oeuvre.estSerie }?.episode?.id, e[1].id)
        m.oublier(m.enCours.first { $0.oeuvre.estSerie }!); XCTAssertFalse(m.enCours.contains { $0.oeuvre.estSerie }); XCTAssertEqual(m.reprise(s, e[0])?.terminee, true)
        m.noter(m.media(s, e[0], e), 900, 3000)
        XCTAssertEqual(m.versions(.film(f)).count, 3); m.choisir(f.versions[2], .film(f)); XCTAssertEqual(m.version(.film(f)).id, f.versions[2].id)
        m.noter(media, 5900, 6000); XCTAssertEqual(m.enCours.map(\.titre), [s.titre])

        await m.finirEcritures()
        let autre = Magasin(reglages: d); await autre.ouvrirDemo()
        XCTAssertEqual(autre.postesFavoris.first?.id, p[1].id); XCTAssertEqual(autre.enCours.count, 1)
    }
    /// Lancement : l'accueil s'affiche avec un extrait, puis les listes complètes le remplacent sans que rien ne bouge.
    @MainActor func testOuvertureRapide() async throws {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        let a = Magasin(reglages: d); await a.ouvrirCache(SourceDemo()); await a.actualiser()
        a.basculerFavori(a.vitrine.tousPostes[9]); a.basculerListe(.serie(a.vitrine.toutesSeries.last!))
        await a.ecrireCache().value; await a.garderAccueil()
        let b = Magasin(reglages: d); await b.ouvrirCache(SourceDemo())
        XCTAssertTrue(b.partiel); XCTAssertEqual(b.vitrine.une, a.vitrine.une); XCTAssertEqual(b.vitrine.filmsRecents, a.vitrine.filmsRecents); XCTAssertEqual(b.vitrine.filmsNotes, a.vitrine.filmsNotes)
        XCTAssertEqual(b.postesFavoris, a.postesFavoris); XCTAssertEqual(b.oeuvresListe, a.oeuvresListe)
        await b.attendreTout()
        XCTAssertFalse(b.partiel); XCTAssertEqual(b.vitrine.nbPostes, a.vitrine.nbPostes); XCTAssertEqual(b.vitrine.nbFilms, a.vitrine.nbFilms); XCTAssertGreaterThan(b.vitrine.numero, 0)
        // Se déconnecter pendant la lecture ne doit pas ramener les listes de l'ancien compte.
        let c = Magasin(reglages: d); await c.ouvrirCache(SourceDemo()); c.deconnecter(); try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(c.vitrine.nbPostes, 0); XCTAssertFalse(c.connecte)
    }
    @MainActor func testRogner() {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let i = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200), format: f).image { c in UIColor.red.setFill(); c.fill(CGRect(x: 40, y: 80, width: 120, height: 30)) }
        let r = Images.rogner(i); XCTAssertEqual(r.size.width, 120, accuracy: 1); XCTAssertEqual(r.size.height, 30, accuracy: 1)
        let h = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200), format: f).image { c in UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 10, width: 60, height: 20)) }
        XCTAssertEqual(Images.rogner(h).size.height, 20, accuracy: 1)
    }
    /// Se déconnecter pendant une lecture ne touche pas à l'historique conservé.
    @MainActor func testDeconnexionEnLecture() async throws {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        let m = Magasin(reglages: d); await m.ouvrirDemo()
        let f = try XCTUnwrap(m.vitrine.films.first?.elements.first), x = m.media(f)
        m.deconnecter(); m.noter(x, 600, 5000); await m.finirEcritures()
        XCTAssertTrue(m.reprises.isEmpty); XCTAssertTrue(d.dictionaryRepresentation().keys.filter { $0.contains("reprises") }.isEmpty)
    }
    @MainActor func testEmpreinte() {
        func c(_ h: String, _ u: String) -> [String] { Magasin.empreinte(Compte(saisie: h, utilisateur: u, motDePasse: "x")!) }
        XCTAssertEqual(c("http://a.test:80", "Moi"), c("A.test:8080", "moi")); XCTAssertNotEqual(c("a.test", "moi")[1], c("a.test", "toi")[1]); XCTAssertEqual(c("a.test", "moi")[0], c("a.test", "toi")[0])
        XCTAssertFalse(c("a.test", "moi").joined().contains("moi"))
    }
    /// Changer de fournisseur : les anciens films gardés ne prennent pas la place des nouveaux.
    @MainActor func testAutreFournisseur() async throws {
        let m = Magasin(reglages: UserDefaults(suiteName: UUID().uuidString)!); await m.ouvrirDemo()
        let d = URL.temporaryDirectory.appending(path: UUID().uuidString), t = Telechargements(dossier: d, configuration: .ephemeral), f = m.vitrine.filmsRecents[0]
        t.ajouter(m.media(f)); XCTAssertEqual(t.cle(f), t.liste[0].id)
        t.archiver(); XCTAssertNil(t.cle(f)); XCTAssertEqual(t.liste.count, 1); t.archiver(); XCTAssertEqual(t.liste[0].id.components(separatedBy: Telecharge.ancien).count, 2)
        t.ajouter(m.media(f)); XCTAssertEqual(t.liste.count, 2); XCTAssertNotEqual(t.liste[0].fichier, t.liste[1].fichier); XCTAssertNotNil(t.cle(f))
    }
    /// Un film téléchargé arrive entier à la télé, et par tranches quand elle avance.
    func testRelaisFichier() async throws {
        let u = FileManager.default.temporaryDirectory.appending(path: "essai-\(UUID().uuidString).mkv"), d = Data((0..<3_200_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
        try d.write(to: u); defer { try? FileManager.default.removeItem(at: u) }
        let r = Relais(); defer { r.arreter() }
        let servi = await r.servir(u, hote: "127.0.0.1"), a = try XCTUnwrap(servi)
        XCTAssertFalse(a.absoluteString.contains("essai-"))
        let (tout, h) = try await URLSession.shared.data(from: a)
        XCTAssertEqual(tout, d); XCTAssertEqual((h as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type"), "video/x-matroska")
        var q = URLRequest(url: a); q.setValue("bytes=3000000-", forHTTPHeaderField: "Range")
        let (bout, g) = try await URLSession.shared.data(for: q)
        XCTAssertEqual(bout, d.suffix(200_000)); XCTAssertEqual((g as? HTTPURLResponse)?.statusCode, 206)
        q.setValue("bytes=9000000-", forHTTPHeaderField: "Range")
        let (_, k) = try await URLSession.shared.data(for: q); XCTAssertEqual((k as? HTTPURLResponse)?.statusCode, 416)
    }
    private func morceau(_ n: Int) -> URL? { Bundle(for: Self.self).url(forResource: "direct-\(n)", withExtension: "seg") }
    /// Un direct pris entre deux images complètes : jamais de son devant une image figée.
    @MainActor func testDemarrageDuDirect() async throws {
        for soigne in [false, true] { for (premier, fin) in [(1, 8), (0, 6)] {
            let direct = premier == 0, f = [morceau(0), morceau(1), morceau(2), morceau(3), morceau(4), morceau(5), morceau(6), morceau(7)]
            let s = ServeurLocal { l in
                if l.contains(".m3u8") { return .init(type: "application/vnd.apple.mpegurl", corps: Data(("#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:2\n#EXT-X-MEDIA-SEQUENCE:\(premier)\n" + (premier..<fin).map { "#EXTINF:1.96,\n/\($0).ts\n" }.joined() + (direct ? "" : "#EXT-X-ENDLIST\n")).utf8)) }
                guard let n = l.split(separator: "/").dropFirst().first?.prefix(1), let i = Int(n), let u = f[i] else { return .init(code: 404) }
                return .init(type: "video/mp2t", fichier: u)
            }
            let ouvert = await s.demarrer(), port = try XCTUnwrap(ouvert)
            let m = MoteurApple(); m.rapide = true; m.soigne = soigne
            let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180)); m.vue.frame = w.bounds; w.addSubview(m.vue); w.isHidden = false
            var pret: Double?; let debut = ProcessInfo.processInfo.systemUptime
            m.evenement = { if case .lecture = $0, pret == nil { pret = ProcessInfo.processInfo.systemUptime - debut } }
            m.ouvrir(URL(string: "http://127.0.0.1:\(port)/l.m3u8")!, a: 0)
            let o = AVPlayerItemVideoOutput(pixelBufferAttributes: nil); m.player.currentItem?.add(o)
            var derniere = -9.0, seul = 0, images = 0
            // Nombre de contrôles (40 ms) où l'on entend le son sans image à l'heure.
            for _ in 0..<110 {
                try await Task.sleep(for: .milliseconds(40))
                let t = m.player.currentTime(); var v = CMTime.invalid
                if o.hasNewPixelBuffer(forItemTime: t), o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &v) != nil { derniere = v.seconds; images += 1 }
                let entendu = m.player.timeControlStatus == .playing && !m.player.isMuted
                if entendu, abs(derniere - t.seconds) > 0.35 { seul += 1 }
            }
            print("DEPART soigné \(soigne) liste \(premier)-\(fin) : prêt \(pret ?? -1), son seul \(seul), saut \(m.saut), images \(images)")
            if soigne { XCTAssertNotNil(pret); XCTAssertLessThan(seul, 5); XCTAssertFalse(m.player.isMuted); XCTAssertGreaterThan(images, 20) }
            m.fermer(); s.arreter()
        } }
    }
    @MainActor func testDemarrageVLC() async throws {
        var d = Data(); for i in 1..<8 { d += try Data(contentsOf: XCTUnwrap(morceau(i))) }
        let corps = d, s = ServeurLocal { _ in .init(type: "video/mp2t", corps: corps) }
        let ouvert = await s.demarrer(), port = try XCTUnwrap(ouvert); defer { s.arreter() }
        do {
            let m = MoteurVLC(); m.direct = true
            let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180)); m.vue.frame = w.bounds; w.addSubview(m.vue); w.isHidden = false
            var pret: Double?, images = 0; let debut = ProcessInfo.processInfo.systemUptime
            m.evenement = { if case .lecture = $0, pret == nil { pret = ProcessInfo.processInfo.systemUptime - debut; images = m.montrees } }
            m.ouvrir(URL(string: "http://127.0.0.1:\(port)/d.ts")!, a: 0)
            // Le fichier commence par quatre secondes de son sans image : VLC les jouerait telles quelles.
            var sourd = 0
            for _ in 0..<80 where pret == nil { try await Task.sleep(for: .milliseconds(100)); if m.retenu, m.position > 0.3 { sourd += 1; XCTAssertEqual(m.volume, 0) } }
            print("DEPART VLC : prêt \(pret ?? -1), images \(images), contrôles muets \(sourd)")
            XCTAssertNotNil(pret); XCTAssertFalse(m.retenu); XCTAssertGreaterThan(images, 0); XCTAssertGreaterThan(sourd, 5); XCTAssertEqual(m.volume, 100)
            m.fermer()
            for _ in 0..<40 where MoteurVLC.arrets > 0 { try await Task.sleep(for: .milliseconds(100)) }
        }
    }
    /// Vu et entamé se lisent sur les affiches ; marquer comme vu vaut pour toutes les versions.
    @MainActor func testVus() async throws {
        let m = Magasin(reglages: UserDefaults(suiteName: UUID().uuidString)!); await m.ouvrirDemo()
        let f = m.vitrine.filmsRecents[0]
        m.noter(m.media(f), 1000, 5000); XCTAssertEqual(m.entames[f.cleListe], 0.2); XCTAssertFalse(m.vus.contains(f.cleListe))
        m.marquerVu(f, true); XCTAssertTrue(m.vus.contains(f.cleListe)); XCTAssertNil(m.entames[f.cleListe]); XCTAssertNil(m.reprise(film: f)); XCTAssertTrue(m.enCours.isEmpty)
        m.marquerVu(f, false); XCTAssertFalse(m.vus.contains(f.cleListe))
        let p = m.vitrine.direct[0].elements; XCTAssertNil(m.precedente(p[0])); m.noterVue(p[1]); m.noterVue(p[0]); XCTAssertEqual(m.precedente(p[0])?.id, p[1].id); m.noterVue(p[1]); XCTAssertEqual(m.precedente(p[1])?.id, p[0].id)
        let r = m.vitrine.chercher("les", max: 1); XCTAssertEqual(r.films.count, 1); XCTAssertGreaterThan(r.nbFilms, 1)
        XCTAssertNil(Magasin.occupation(InfosCompte(expiration: nil, connexionsMax: 1, connexionsActives: 0))); XCTAssertNil(Magasin.occupation(InfosCompte(expiration: nil, connexionsMax: 0, connexionsActives: 3)))
        XCTAssertNotNil(Magasin.occupation(InfosCompte(expiration: nil, connexionsMax: 1, connexionsActives: 1)))
        m.reseauCher = { true }; XCTAssertEqual(m.delaiCatalogue, 86400); m.reseauCher = { false }; XCTAssertEqual(m.delaiCatalogue, 21600)
    }
    /// Le fichier complet : rien de lisible sans le mot de passe, et la moindre altération se voit.
    @MainActor func testSauvegardeScellee() async throws {
        let clair = try PropertyListSerialization.data(fromPropertyList: ["aura": 1, "langue": "vo", "note": "http://serveur.test/secret"] as [String: Any], format: .xml, options: 0)
        let f = try XCTUnwrap(Scelle.fermer(clair, "mot de passé"))
        XCTAssertTrue(Scelle.estScelle(f)); XCTAssertFalse(Scelle.estScelle(clair)); XCTAssertNil(f.range(of: Data("serveur.test".utf8)))
        XCTAssertNotEqual(f, Scelle.fermer(clair, "mot de passé"), "un sel neuf à chaque fois")
        XCTAssertEqual(Scelle.ouvrir(f, "mot de passe\u{301}"), clair, "le même accent, saisi autrement"); XCTAssertNil(Scelle.ouvrir(f, "mot de passe"))
        var g = f; g[g.count - 20] ^= 1; XCTAssertNil(Scelle.ouvrir(g, "mot de passé"))
        g = f; g[8] = 0xFF; XCTAssertNil(Scelle.ouvrir(g, "mot de passé")); XCTAssertNil(Scelle.ouvrir(f.prefix(40), "x"))
        let m = Magasin(reglages: UserDefaults(suiteName: UUID().uuidString)!)
        let refus = await m.restaurer(f, "faux"); XCTAssertEqual(refus, .motFaux); XCTAssertEqual(m.langue, "vf")
        let bon = await m.restaurer(f, "mot de passé"); XCTAssertEqual(bon, .bon); XCTAssertEqual(m.langue, "vo")
        await m.ouvrirDemo(); let demo = await m.exporterComplet("12345678"); XCTAssertNil(demo)
    }
    @MainActor func testSansImages() throws {
        let j = #"{"a":{"position":1,"episode":{"image":"http://serveur.test/x.jpg","titre":"T"},"suivant":{"image":"http://serveur.test/y.jpg"}}}"#
        let t = String(decoding: Magasin.sansImages(Data(j.utf8)), as: UTF8.self)
        XCTAssertFalse(t.contains("serveur.test")); XCTAssertTrue(t.contains("titre"))
        XCTAssertFalse(Reprise(position: 1e300, duree: 5, date: .now).plausible); XCTAssertTrue(Reprise(position: 60, duree: 5000, date: .now).plausible)
    }
    func testRythme() {
        let d = UserDefaults(suiteName: UUID().uuidString)!
        var r = Rythme(d); r.zap(100); XCTAssertEqual(r.delai(100), Rythme.vif)
        r.zap(100.5); XCTAssertEqual(r.delai(100.5), Rythme.prudent, "zapping en rafale"); r.zap(110); XCTAssertEqual(r.delai(110), Rythme.vif)
        r.soupconner(); r.reussite(); r.reussite(); r.soupconner(); r.reussite(); XCTAssertEqual(r.delai(110), Rythme.vif); r.soupconner(); r.zap(120); r.reussite(); XCTAssertEqual(r.delai(120), Rythme.vif, "chaîne morte")
        for _ in 0..<3 { r.soupconner(); r.innocenter(); r.reussite() }; XCTAssertEqual(r.delai(120), Rythme.vif, "HLS mort, VLC marche")
        for _ in 0..<2 { r.soupconner(); r.reussite() }; XCTAssertEqual(r.delai(110), Rythme.prudent); XCTAssertEqual(Rythme(d).delai(0), Rythme.prudent)
        XCTAssertFalse(r.quatreKVLC); r.noter4K(1, apple: false); r.noter4K(1, apple: false); XCTAssertFalse(r.quatreKVLC); r.noter4K(2, apple: false); XCTAssertTrue(r.quatreKVLC); r.noter4K(3, apple: true); XCTAssertFalse(r.quatreKVLC)
    }
    func testRangees() {
        var l = Rangee.lire("sport,-films,inconnue"); XCTAssertEqual(l.prefix(2).map(\.genre), [.sport, .films]); XCTAssertFalse(l[1].visible); XCTAssertEqual(l.count, Rangee.Genre.allCases.count)
        l.swapAt(0, 1); XCTAssertEqual(Rangee.lire(Rangee.ecrire(l)), l)
    }
    @MainActor func testSauvegarde() async throws {
        let a = Magasin(reglages: UserDefaults(suiteName: UUID().uuidString)!), b = Magasin(reglages: UserDefaults(suiteName: UUID().uuidString)!)
        a.langue = "vo"; a.ranger(a.rangees.reversed())
        let u = try XCTUnwrap(a.exporter()); let ok = await b.importer(try XCTUnwrap(Magasin.lireFichier(u))); XCTAssertTrue(ok); XCTAssertEqual(b.langue, "vo"); XCTAssertEqual(b.rangees, a.rangees)
    }
    func testSilence() { XCTAssertEqual(Veilleuse.silence.count, 44 + 16_000) }
    func testTaillesAffiches() {
        XCTAssertEqual(Images.adapter("https://image.tmdb.org/t/p/w600_and_h900_bestv2/x.jpg", 340), "https://image.tmdb.org/t/p/w342/x.jpg")
        XCTAssertEqual(Images.adapter("http://a.test/x.jpg", 340), "http://a.test/x.jpg")
    }
    /// Pause du direct : la liste du fournisseur est copiée, puis redonnée au lecteur par l'iPhone lui-même.
    func testEnregistreur() async throws {
        FauxServeur.reponses = ["/live/d.m3u8": (200, "application/x-mpegURL", Data("#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXT-X-MEDIA-SEQUENCE:7\n#EXTINF:4,\na7.ts\n#EXTINF:3.5,\na8.ts\n".utf8)),
                                "/live/a7.ts": (200, "video/mp2t", Data("sept".utf8)), "/live/a8.ts": (200, "video/mp2t", Data("huit!".utf8))]
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [FauxServeur.self]
        let e = Enregistreur(URL(string: "http://faux.test/live/d.m3u8")!, configuration: c)
        e.demarrer(); defer { e.arreter() }
        for _ in 0..<50 where e.duree < 7 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(e.duree, 7.5, accuracy: 0.01); XCTAssertEqual(e.debutDirect ?? 0, 7.5, accuracy: 0.01)
        let adresse = await e.adresse(), u = try XCTUnwrap(adresse)
        let (l, _) = try await URLSession.shared.data(from: u)
        XCTAssertTrue(String(decoding: l, as: UTF8.self).contains("#EXTINF:3.500,\n1.ts"))
        var q = URLRequest(url: u.deletingLastPathComponent().appending(path: "1.ts")); q.setValue("bytes=1-2", forHTTPHeaderField: "Range")
        let (m, r) = try await URLSession.shared.data(for: q)
        XCTAssertEqual(String(decoding: m, as: UTF8.self), "ui"); XCTAssertEqual((r as? HTTPURLResponse)?.statusCode, 206)
        let (_, refus) = try await URLSession.shared.data(from: u.deletingLastPathComponent().deletingLastPathComponent().appending(path: "x/1.ts"))
        XCTAssertEqual((refus as? HTTPURLResponse)?.statusCode, 404)
    }
    func testBornes() {
        XCTAssertEqual(ServeurLocal.bornes("Range: bytes=0-", 10), 0..<10); XCTAssertEqual(ServeurLocal.bornes("range: bytes=-3", 10), 7..<10); XCTAssertEqual(ServeurLocal.bornes("Range: bytes=8-99", 10), 8..<10); XCTAssertNil(ServeurLocal.bornes("Range: bytes=12-", 10))
    }
    @MainActor func testTelechargement() async throws {
        FauxServeur.reponses = ["/movie/a.mp4": (200, "video/mp4", Data(count: 400_000)), "/movie/b.mp4": (404, "text/html", Data("non".utf8))]
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [FauxServeur.self]
        let d = URL.temporaryDirectory.appending(path: UUID().uuidString), t = Telechargements(dossier: d, configuration: c)
        t.wifiSeul = false
        t.adresse = { URL(string: "http://faux.test/movie/\($0.id == "film-100" ? "a" : "b").mp4") }
        let m = Magasin(reglages: UserDefaults(suiteName: UUID().uuidString)!); await m.ouvrirDemo()
        func media(_ i: Int) -> Media { var x = m.media(m.vitrine.filmParId[i]!); x.flux = [Flux(url: URL(string: "http://faux.test/movie/x.mp4")!, moteur: .natif, format: .mp4)]; return x }
        t.bloquer(true); t.ajouter(media(100)); t.ajouter(media(101)); XCTAssertEqual(t.liste.map(\.etat), [.attente, .attente])
        t.bloquer(false)
        for _ in 0..<60 where t.liste.contains(where: { $0.etat == .attente || $0.etat == .encours }) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(t.liste.map(\.etat), [.fini, .erreur])
        // Une fois sur l'iPhone, le fichier passe devant le serveur, y compris vers la télé.
        m.fichierLocal = { t.local($0) }
        let f = m.media(m.vitrine.filmParId[100]!); XCTAssertEqual(f.flux.first?.url.isFileURL, true); XCTAssertEqual(EnvoiTele.plan(f).first?.url.isFileURL, true); XCTAssertGreaterThan(EnvoiTele.plan(f).count, 1)
        // L'appli relancée retrouve sa liste.
        XCTAssertEqual(Telechargements(dossier: d, configuration: .ephemeral).liste.first?.etat, .fini)
        t.retirer("film-100"); XCTAssertNil(t.local("film-100"))
    }
    /// Un film de 240 Mo qui change de main en route (réglage, écran éteint, retour, lecture) arrive entier et dans l'ordre.
    @MainActor func testTelechargementsQuiChangentDeMain() async throws {
        let avant = UserDefaults.standard.object(forKey: "telechargements.wifi"); defer { UserDefaults.standard.set(avant, forKey: "telechargements.wifi") }
        var bloc = Data(count: 1_000_000); let gros = URL.temporaryDirectory.appending(path: "gros-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: gros) }
        FileManager.default.createFile(atPath: gros.path, contents: nil); let h = try FileHandle(forWritingTo: gros)
        for i in 0..<240 { bloc[0] = UInt8(i); bloc[999_999] = UInt8(255 - i); try h.write(contentsOf: bloc) }; try h.close()
        let s = ServeurLocal { l in l.contains("absent") ? .init(code: 404) : .init(type: "video/mp4", fichier: gros) }
        let ouvert = await s.demarrer(), port = try XCTUnwrap(ouvert); defer { s.arreter() }
        let m = Magasin(reglages: UserDefaults(suiteName: UUID().uuidString)!); await m.ouvrirDemo()
        let u = URL(string: "http://127.0.0.1:\(port)/film.mp4")!
        var x = m.media(m.vitrine.filmParId[100]!); x.flux = [Flux(url: u, moteur: .natif, format: .mp4)]
        let d = URL.temporaryDirectory.appending(path: UUID().uuidString), t = Telechargements(dossier: d, session: "essai.\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: d) }
        t.adresse = { _ in u }; t.sursis = 0
        func attendre(_ s: Double, _ c: () -> Bool) async throws { for _ in 0..<Int(s * 100) where !c() { try await Task.sleep(for: .milliseconds(10)) } }
        for cas in ["ouverte", "reglage", "fermee", "allerRetour", "lecture"] {
            t.wifiSeul = cas == "reglage"
            let debut = Date.now
            t.ajouter(x); try await attendre(10) { (t.liste.first?.total ?? 0) > 0 }
            let quand = t.liste.first?.octets ?? -1
            switch cas {
            case "reglage": t.wifiSeul = false
            case "fermee": t.premierPlan(false)
            case "allerRetour": t.premierPlan(false); try await Task.sleep(for: .milliseconds(400)); t.premierPlan(true)
            case "lecture": XCTAssertTrue(t.bloquer(true) || t.liste.first?.etat == .fini); try await Task.sleep(for: .milliseconds(300)); t.bloquer(false)
            default: break
            }
            try await attendre(90) { t.liste.first?.etat == .fini || t.liste.first?.etat == .erreur }
            print("CHANGE \(cas) : \(t.liste.first?.etat.rawValue ?? "?") \(t.liste.first?.motif ?? "") bascule à \(quand), \(Date.now.timeIntervalSince(debut)) s")
            XCTAssertEqual(t.liste.first?.etat, .fini, cas)
            if let f = t.local("film-100") { XCTAssertTrue(FileManager.default.contentsEqual(atPath: f.path, andPath: gros.path), cas) }
            if cas == "fermee" { t.premierPlan(true); try await Task.sleep(for: .seconds(1)) }
            t.retirer("film-100")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: d.path), ["liste.json"], cas)
        }
        t.adresse = { _ in URL(string: "http://127.0.0.1:\(port)/absent.mp4")! }
        t.ajouter(x); try await attendre(10) { t.liste.first?.etat == .erreur }; XCTAssertEqual(t.liste.first?.etat, .erreur); t.retirer("film-100")
    }
    /// Un MKV au son Dolby arrive sur la télé en AAC : bons canaux, bonne heure, aucun trou entre les morceaux.
    func testSonDolbyPourLaTele() throws {
        let u = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "film-dolby", withExtension: "mkv")), m = try XCTUnwrap(Matroska(u))
        let d = try XCTUnwrap(Decoupage(m, conversion: SonTele.conversion)); XCTAssertTrue(d.pret)
        for n in 0..<2 {
            var t = try XCTUnwrap(d.reponse("a\(n).mp4")).corps
            for k in 0..<d.nombre { t += try XCTUnwrap(d.reponse("a\(n)-\(k).m4s")).corps }
            let f = URL.temporaryDirectory.appending(path: "son-\(UUID().uuidString).m4a"); try t.write(to: f); defer { try? FileManager.default.removeItem(at: f) }
            let l = try AVAudioFile(forReading: f), b = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: l.processingFormat, frameCapacity: AVAudioFrameCount(l.length))); try l.read(into: b)
            let v = try XCTUnwrap(b.floatChannelData), nb = Int(b.frameLength), r = l.processingFormat.sampleRate
            XCTAssertEqual(l.processingFormat.channelCount, 2)
            func force(_ c: Int, _ a: Double, _ z: Double) -> Float { let i = Int(a * r), j = min(nb, Int(z * r)); return j > i ? (stride(from: i, to: j, by: 1).reduce(Float(0)) { $0 + v[c][$1] * v[c][$1] } / Float(j - i)).squareRoot() : 0 }
            let seuil: Float = 0.05, debut = stride(from: 2.5, to: 3.5, by: 0.002).first { force(0, $0, $0 + 0.004) > seuil } ?? 0
            let creux = stride(from: 3.2, to: Double(nb) / r - 0.2, by: 0.01).map { force(0, $0, $0 + 0.01) }.min() ?? 0
            print("DOLBY \(n) : gauche seule \(force(0, 1.2, 1.8)) / \(force(1, 1.2, 1.8)), centre \(force(0, 4, 5)) / \(force(1, 4, 5)), arrivée \(debut) s, creux \(creux), durée \(Double(nb) / r)")
            XCTAssertGreaterThan(force(0, 1.2, 1.8), 0.15); XCTAssertLessThan(force(1, 1.2, 1.8), 0.02)
            XCTAssertGreaterThan(force(0, 4, 5), 0.1); XCTAssertEqual(force(0, 4, 5), force(1, 4, 5), accuracy: 0.02)
            XCTAssertEqual(debut, 3, accuracy: 0.03); XCTAssertGreaterThan(creux, 0.1); XCTAssertEqual(Double(nb) / r, 14, accuracy: 0.2)
        }
    }
    /// Le même film, servi comme à la télé et lu par le lecteur d'Apple : image, deux langues, sous-titres, avance rapide.
    @MainActor func testMkvEnMorceaux() async throws {
        let u = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "film-dolby", withExtension: "mkv")), r = Relais(); defer { r.arreter() }
        let servi = await r.decouper(u, francais: true, ajout: Srt.vtt([Replique(debut: 1, fin: 2, texte: "Ajouté")], decalage: 0.5), hote: "127.0.0.1"), a = try XCTUnwrap(servi)
        let (liste, _) = try await URLSession.shared.data(from: a); let texte = String(decoding: liste, as: UTF8.self)
        XCTAssertTrue(texte.contains("Ajoutés dans Aura")); XCTAssertFalse(a.absoluteString.contains("dolby"))
        let (v, _) = try await URLSession.shared.data(from: a.deletingLastPathComponent().appending(path: "sous.vtt")); XCTAssertTrue(String(decoding: v, as: UTF8.self).contains("00:00:01.500 --> 00:00:02.500"))
        let (_, non) = try await URLSession.shared.data(from: a.deletingLastPathComponent().appending(path: "a9-0.m4s")); XCTAssertEqual((non as? HTTPURLResponse)?.statusCode, 404)
        let p = AVPlayer(url: a), w = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180)), c = AVPlayerLayer(player: p); c.frame = w.bounds; w.layer.addSublayer(c); w.isHidden = false
        p.isMuted = true; p.play()
        for _ in 0..<150 where p.currentTime().seconds < 2 { try await Task.sleep(for: .milliseconds(100)) }
        let i = try XCTUnwrap(p.currentItem), sons = try await i.asset.loadMediaSelectionGroup(for: .audible), duree = try await i.asset.load(.duration).seconds
        print("MORCEAUX : \(i.status.rawValue) \(String(describing: i.error)), position \(p.currentTime().seconds), durée \(duree), sons \(sons?.options.map(\.displayName) ?? []), image \(c.isReadyForDisplay)")
        XCTAssertGreaterThan(p.currentTime().seconds, 1.9); XCTAssertEqual(duree, 14, accuracy: 0.3); XCTAssertEqual(sons?.options.count, 3); XCTAssertTrue(c.isReadyForDisplay)
        await p.seek(to: CMTime(seconds: 9, preferredTimescale: 600))
        for _ in 0..<80 where p.currentTime().seconds < 10 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertGreaterThan(p.currentTime().seconds, 9.9); p.pause()
        let plan = EnvoiTele.plan(Media(id: "film-1", titre: "", sousTitre: "", image: nil, contexte: .externe(direct: false), flux: Magasin.locaux(u)))
        XCTAssertEqual(plan.map(\.decoupe), [true, false])
    }
    func testDiag() throws {
        let u = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "film-dolby", withExtension: "mkv")), m = try XCTUnwrap(Matroska(u))
        for p in m.sons {
            print("DIAG \(p.codec) \(p.frequence) \(p.canaux) prive \(p.prive.count)")
            var l: [(Data, Int64)] = []
            m.parcourir(m.reperes[0].groupe) { b, _ in if b.piste == p.numero { for z in b.images { l.append((m.octets(z), Int64((m.secondes(b.temps) * 48000).rounded()))) } }; return l.count < 40 }
            print("DIAG paquets \(l.count) \(l.first?.0.prefix(8).map { String($0, radix: 16) } ?? [])")
            let t = Date.now, s = p.prive.withUnsafeBytes { aura_son_ouvrir(p.codec, Int32(p.frequence), Int32(p.canaux), $0.bindMemory(to: UInt8.self).baseAddress, Int32($0.count)) }
            print("DIAG ouvert \(s != nil)"); guard let s else { continue }
            for (d, _) in l.prefix(5) { var o: UnsafePointer<Float>?; print("DIAG decode \(d.withUnsafeBytes { aura_son_decoder(s, $0.bindMemory(to: UInt8.self).baseAddress, Int32($0.count), &o) })") }
            aura_son_fermer(s)
            let r = DecodeurSon.stereo(p, l); print("DIAG stereo \(r?.sons.count ?? -1) en \(Date.now.timeIntervalSince(t)) s")
        }
        let mix = [Float](repeating: 0.1, count: 20 * 2048); var o = [UInt8](repeating: 0, count: 20 * 1536), t = [Int32](repeating: 0, count: 20)
        print("DIAG aac \(aura_aac_encoder(mix, 20, &o, Int32(o.count), &t)) \(t)")
    }
    func testPlage() {
        XCTAssertEqual(Ecrivain.plage("bytes 100-999/1000")?.0, 100); XCTAssertEqual(Ecrivain.plage("bytes 100-999/1000")?.1, 1000)
        XCTAssertEqual(Ecrivain.plage("bytes 0-9/*")?.1, 0); XCTAssertNil(Ecrivain.plage(nil)); XCTAssertNil(Ecrivain.plage("n'importe quoi"))
    }
    @MainActor func testEchange() async throws {
        let m = Magasin(reglages: UserDefaults(suiteName: UUID().uuidString)!); await m.ouvrirDemo()
        let s = m.vitrine.seriesRecentes[0], e = try await m.details(.serie(s)).episodes, seul = m.postesFavoris.count
        let tv: Echange.Valeurs = ["aspect": .entier(1), "fav_live": .ensemble(["9003", "9010"]), "fav_vod": .ensemble(["100"]), "watched": .ensemble([]),
                                   "continue": .texte(Echange.texte([.init(cle: "vod:103", position: 600, duree: 6000, date: .now), .init(cle: "ep:\(s.id):\(e[1].id)", position: 0, duree: 0, date: .now, suivant: true)]))]
        let r = await m.recevoir(tv)
        // 9003 est la 4K d'une chaîne déjà favorite : pas de doublon.
        XCTAssertEqual(m.postesFavoris.count, seul + 1, r); XCTAssertTrue(m.oeuvresListe.contains { $0.id == "film-100" })
        XCTAssertEqual(m.reprise(film: m.vitrine.filmParId[103]!)?.position, 600); XCTAssertEqual(m.enCours.first { $0.oeuvre.id == s.cleListe }?.episode?.id, e[1].id)
        let v = m.completer(tv)
        XCTAssertEqual(v["aspect"], .entier(1)); XCTAssertTrue(Echange.ensemble(v, "fav_live").contains("9003")); XCTAssertEqual(Echange.ensemble(v, "fav_live").count, m.postesFavoris.count)
        XCTAssertTrue(Echange.reprises(v).contains { $0.cle == "ep:\(s.id):\(e[1].id)" && $0.suivant })
        m.retenirEchange()
        // Retiré sur la TV depuis : retiré ici aussi.
        var apres = v; apres["fav_vod"] = .ensemble(Echange.ensemble(v, "fav_vod").subtracting(["100"])); _ = await m.recevoir(apres)
        XCTAssertFalse(m.oeuvresListe.contains { $0.id == "film-100" })
    }
    func testWidgets() throws { let d = try JSONEncoder().encode(ContenuWidgets.exemple); XCTAssertEqual(try JSONDecoder().decode(ContenuWidgets.self, from: d).films.count, 8); XCTAssertNotNil(ContenuWidgets.dossier, "Le groupe partagé manque") }
    @MainActor func testChargerGrille() async throws {
        FauxServeur.reponses = ["/xmltv.php": (200, "text/xml", Data("<tv></tv>".utf8)), "/refus.php": (403, "text/html", Data())]
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [FauxServeur.self]
        let bon = await Magasin.chargerGrille(URL(string: "http://faux.test/xmltv.php")!, c) { _ in }
        XCTAssertEqual(try String(contentsOf: bon.get(), encoding: .utf8), "<tv></tv>")
        let refus = await Magasin.chargerGrille(URL(string: "http://faux.test/refus.php")!, c) { _ in }
        guard case .failure(let e) = refus else { return XCTFail("Un refus passe pour une réussite") }
        XCTAssertEqual(e as? ErreurAura, .serveur(403))
        // Arrêter rend la main tout de suite.
        let t = Task { await Magasin.chargerGrille(URL(string: "http://10.255.255.1/xmltv.php")!, .ephemeral) { _ in } }
        try await Task.sleep(for: .milliseconds(300)); t.cancel()
        guard case .failure = await t.value else { return XCTFail("L'arrêt ne coupe pas le téléchargement") }
    }
}
