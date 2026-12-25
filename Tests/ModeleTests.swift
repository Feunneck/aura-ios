import XCTest
@testable import Aura

/// Tout ce qui ne dépend pas de l'iPhone : lecture du serveur, regroupement, recherche, adresses.
final class ModeleTests: XCTestCase {
    func json(_ s: String) -> Any { try! JSONSerialization.jsonObject(with: Data(s.utf8)) }
    let compte = Compte(saisie: "http://h.test:80", utilisateur: "moi", motDePasse: "a+b")!

    func testSaisieDuCompte() {
        let a = Compte(saisie: " serveur.test:8080 ", utilisateur: "moi", motDePasse: "a+b")!
        XCTAssertEqual(a.serveur.absoluteString, "http://serveur.test:8080")
        let b = Compte(saisie: "https://x.test:443/get.php?username=u1&password=p1&type=m3u_plus", utilisateur: "", motDePasse: "")!
        XCTAssertEqual([b.utilisateur, b.motDePasse, b.serveur.absoluteString], ["u1", "p1", "https://x.test:443"])
        XCTAssertNil(Compte(saisie: "serveur.test", utilisateur: "", motDePasse: ""))
        XCTAssertNil(Compte(saisie: "", utilisateur: "a", motDePasse: "b"))
    }
    func testAdresses() {
        let s = SourceXtream(compte: compte), c = Chaine(id: 42, nom: "X", logo: nil, categorie: "")
        XCTAssertEqual(s.adresse("get_live_streams").absoluteString, "http://h.test:80/player_api.php?username=moi&password=a%2Bb&action=get_live_streams")
        XCTAssertEqual(s.flux(.chaine(c)).map(\.url.absoluteString), ["http://h.test:80/live/moi/a+b/42.m3u8", "http://h.test:80/live/moi/a+b/42.ts"])
        var p = Programme(titre: "T", resume: "", debut: Date(timeIntervalSince1970: 0), fin: Date(timeIntervalSince1970: 5400))
        XCTAssertTrue(s.flux(.rediffusion(c, p)).isEmpty)
        p.debutServeur = "2026-12-24 20:05:00"
        XCTAssertEqual(s.flux(.rediffusion(c, p)).first?.url.absoluteString, "http://h.test:80/timeshift/moi/a+b/90/2026-12-24:20-05/42.m3u8")
        let e = Episode(id: 7, saison: 1, numero: 1, titre: "", resume: "", image: nil, duree: nil, format: "mkv")
        XCTAssertEqual(s.flux(.episode(e)).map(\.moteur), [.vlc]); XCTAssertEqual(s.flux(.episode(e))[0].url.lastPathComponent, "7.mkv")
    }
    func testChainesTolerantes() throws {
        let l = try Lecture.chaines(json(##"[{"stream_id":"12","name":" FR: Un FHD ","stream_icon":"","category_id":3,"tv_archive":"1","tv_archive_duration":"3"},{"stream_id":12,"name":"doublon"},{"stream_id":13,"name":"===== FRANCE ====="},{"name":"sans id"},{"stream_id":14,"name":"Deux","stream_icon":null,"category_id":"4"},null]"##))
        XCTAssertEqual(l.map(\.id), [12, 14])
        XCTAssertEqual(l[0].categorie, "3"); XCTAssertNil(l[0].logo); XCTAssertEqual(l[0].archive, 3)
        XCTAssertEqual(l[0].nom, "FR: Un FHD"); XCTAssertFalse(l[0].guide)
        XCTAssertThrowsError(try Lecture.chaines(json(#"{"user_info":{"auth":0}}"#)))
    }
    func testNoms() {
        for (a, b) in [("|FR| TF1 4K HDR UHD (Version Longue)", "TF1"), ("|FR| CANAL+ FHD+ (Version Longue)", "CANAL+"), ("|FR| CANAL J HD", "CANAL J"), ("|AR| STADE_3 HD", "STADE 3 · AR"), ("|LIGUE 1+| MATCH 2 SD (MULTI AUDIO)", "MATCH 2 · LIGUE 1+"), ("|FR| TV5 MONDE SD", "TV5 MONDE"), ("RTL 9", "RTL 9"), ("HD", "HD"), ("|FR| BFM 2 HD", "BFM 2")] {
            XCTAssertEqual(Regroupement.chaine(a).nom, b, a)
        }
        XCTAssertNotEqual(Regroupement.chaine("|FR| CANAL+ HD").groupe, Regroupement.chaine("|FR| CANAL HD").groupe)
        for (a, t, an) in [("Avengers : Endgame (MULTI) FHD 2019", "Avengers : Endgame", 2019), ("|IMAX UHD| Aquaman (2018)", "Aquaman", 2018), ("Superman (4K) HDR10+ 2025", "Superman", 2025), ("Le Charles (FR)", "Le Charles", nil), ("1917", "1917", nil), ("Kin : le commencement 2018", "Kin : le commencement", 2018)] as [(String, String, Int?)] {
            let r = Regroupement.titre(a); XCTAssertEqual(r.titre, t); XCTAssertEqual(r.annee, an, a)
        }
        XCTAssertTrue(Regroupement.estSeparateur("■■ CINÉMA ■■")); XCTAssertFalse(Regroupement.estSeparateur("CANAL+"))
        XCTAssertEqual(Categorie(id: "1", nom: "COMEDIE ( STUDIO A| STUDIO B | STUDIO C )").nomCourt, "Comedie"); XCTAssertEqual(Categorie(id: "1", nom: "FILMS DE SURVIE").nomCourt, "Films de Survie")
        XCTAssertTrue(Categorie(id: "1", nom: "XXX +18").estAdulte); XCTAssertFalse(Categorie(id: "1", nom: "Films 2018").estAdulte)
    }
    /// SD, HD et Full HD dans trois catégories, une seule carte TF1 à l'arrivée.
    func testRegroupement() {
        let cats = [Categorie(id: "1", nom: "FR TNT SD (FRANCE)"), Categorie(id: "2", nom: "FR TNT HD (France)"), Categorie(id: "3", nom: "FR TNT FHD / 4K (France)"), Categorie(id: "4", nom: "FR STADES (France)")]
        let f = Regroupement.fusionner(cats)
        XCTAssertEqual(f.categories.map(\.nom), ["FR TNT (France)", "FR STADES (France)"]); XCTAssertEqual(f.vers["3"], "1")
        let c = { (i: Int, n: String, k: String) in Chaine(id: i, nom: n, logo: nil, categorie: k, guide: i == 12) }
        let p = Poste.regrouper([c(10, "|FR| TF1 SD", "1"), c(11, "|FR| TF1 HD", "2"), c(12, "|FR| TF1 FHD", "3"), c(13, "|FR| TF1 4K HDR UHD (Version Longue)", "3"), c(14, "|FR| M6 SD", "1"), c(15, "|BE| TF1 HD", "4")], categories: Dictionary(uniqueKeysWithValues: cats.map { ($0.id, $0.nom) }), vers: f.vers)
        XCTAssertEqual(p.map(\.nom), ["TF1", "M6", "TF1 · BE"]); XCTAssertEqual(p[0].variantes.map(\.id), [12, 13, 11, 10]); XCTAssertEqual(p[0].qualites, ["4K", "FHD", "HD", "SD"])
        XCTAssertEqual(p[0].categories, ["1"]); XCTAssertEqual(p[0].pourGuide.id, 12); XCTAssertEqual(p[0].variantes[1].etiquette, "4K HDR UHD · Version Longue"); XCTAssertFalse(p[2].francais)
    }
    func testReplaySurUneSeuleQualite() {
        let p = Poste.regrouper([Chaine(id: 1, nom: "TF1 FHD", logo: nil, categorie: "", guide: true), Chaine(id: 2, nom: "TF1 SD", logo: nil, categorie: "", archive: 3, guide: true)], categories: [:], vers: [:])[0]
        XCTAssertEqual(p.id, 1); XCTAssertEqual(p.pourGuide.id, 2); XCTAssertEqual(p.archive, 3)
    }
    func testVersions() throws {
        let f = try Lecture.films(json(#"[{"stream_id":1,"name":"Dune (MULTI) FHD 2021","tmdb":"438631"},{"stream_id":2,"name":"Dune (4K) HDR 2021","tmdb":"438631"},{"stream_id":3,"name":"Dune (VOSTFR) HD"},{"stream_id":4,"name":"Alien (FR) 1979"},{"stream_id":5,"name":"Alien FHD 2025"},{"stream_id":6,"name":"Alien SD"}]"#))
        XCTAssertEqual(f.map { $0.versions.map(\.id) }, [[1, 2, 3], [4], [5], [6]])
        XCTAssertEqual(Regroupement.preferer(f[0].versions, \.langue, choix: "vf").map(\.id), [1, 2, 3]); XCTAssertEqual(f[0].versions.map(\.langue), ["MULTI", nil, "VOSTFR"])
    }
    func testQualiteAutomatique() {
        var q = AutoQualite(0); q.pret(1)
        q.tampon(20); XCTAssertEqual(q.seconde(21, palier: 0, paliers: 3, plafond: 0, lecture: false, reserve: nil), .rester)
        XCTAssertEqual(q.seconde(23, palier: 0, paliers: 3, plafond: 0, lecture: false, reserve: nil), .descendre)
        q.pret(24); XCTAssertEqual(q.seconde(100, palier: 1, paliers: 3, plafond: 0, lecture: true, reserve: 8), .rester)
        XCTAssertEqual(q.seconde(210, palier: 1, paliers: 3, plafond: 1, lecture: true, reserve: 8), .rester, "jamais au-dessus du plafond")
        XCTAssertEqual(q.seconde(210, palier: 1, paliers: 3, plafond: 0, lecture: true, reserve: 8), .monter)
        q.pret(211); q.tampon(230); XCTAssertEqual(q.seconde(233, palier: 0, paliers: 3, plafond: 0, lecture: false, reserve: nil), .descendre)
        XCTAssertEqual(q.attente, 360, "remontée ratée : on attend deux fois plus longtemps")
    }
    func testSport() {
        let l = Calendrier.ligues[0]
        let j = json(#"{"leagues":[{"calendarType":"day","calendar":["2026-12-26T08:00Z"]}],"events":[{"id":"9","competitions":[{"date":"2026-12-26T20:00Z","status":{"displayClock":"67'","period":2,"type":{"name":"STATUS_SECOND_HALF","state":"in"}},"competitors":[{"homeAway":"away","score":"1","team":{"shortDisplayName":"Lens","logo":"http://i/l.png"}},{"homeAway":"home","score":"2","team":{"shortDisplayName":"PSG","logo":"http://i/countries/p.png"}}]}]}]}"#)
        let m = Calendrier.lire(j, l)[0]
        XCTAssertEqual(m.titre, "PSG – Lens"); XCTAssertEqual(m.etat, .direct); XCTAssertEqual(m.horloge, "67'"); XCTAssertEqual([m.scoreDomicile, m.scoreExterieur], [2, 1]); XCTAssertNil(m.logoDomicile); XCTAssertEqual(Calendrier.jours(j), ["20261226"])
        let p = { (t: String, d: Double) in Programme(titre: t, resume: "", debut: m.debut.addingTimeInterval(d), fin: m.debut.addingTimeInterval(7000)) }
        XCTAssertTrue(Diffuseur.annonce(p("Football : Paris SG / Lens", -900), m)); XCTAssertFalse(Diffuseur.annonce(p("Football : Lyon / Lens", -900), m)); XCTAssertFalse(Diffuseur.annonce(p("Paris SG / Lens", -9000), m))
        let postes = Poste.regrouper(["|LIGUE 1+| MATCH 2 HD", "|LIGUE 1+| MATCH 10 HD", "|FR| LIGUE 1+ HD", "|AR| LIGUE 1+ HD"].enumerated().map { Chaine(id: $0.offset, nom: $0.element, logo: nil, categorie: "") }, categories: [:], vers: [:])
        XCTAssertEqual(Diffuseur.ligue1.chaines(postes, [:]).map(\.id), [2, 0, 1])
        XCTAssertEqual(Calendrier.grandPrix("MSC Cruises São Paulo Grand Prix"), "GP de São Paulo"); XCTAssertEqual(Calendrier.grandPrix("Mexico City Grand Prix"), "GP de Mexico")
    }
    func testTmdb() {
        let f = Tmdb.fiche(json(#"{"backdrop_path":"/b.jpg","vote_average":7.8,"vote_count":900,"images":{"logos":[{"iso_639_1":"en","file_path":"/en.png","vote_average":9},{"iso_639_1":"fr","file_path":"/fr.png","vote_average":5}]},"credits":{"cast":[{"id":1,"name":"A","character":"B","profile_path":null}]},"belongs_to_collection":{"id":5,"name":"Saga"},"release_dates":{"results":[{"iso_3166_1":"FR","release_dates":[{"certification":""},{"certification":"12"}]}]}}"#))
        XCTAssertEqual(f.logo, "https://image.tmdb.org/t/p/w500/fr.png"); XCTAssertEqual(f.age, "12+"); XCTAssertEqual(f.saga, 5); XCTAssertEqual(f.distribution.first?.role, "B")
    }
    func testFilmsEtSeries() throws {
        let f = try Lecture.films(json(#"[{"stream_id":5,"name":"L'Été Bleu (MULTI) 2021","rating":"7,5","added":"1700000000","category_id":"9","container_extension":"mkv","stream_icon":"http://i.test/a.jpg"},{"stream_id":6,"name":"X","rating":0,"stream_icon":"n/a"}]"#))
        XCTAssertEqual(f[0].titre, "L'Été Bleu"); XCTAssertEqual(f[0].cle, "l ete bleu"); XCTAssertEqual(f[0].annee, 2021); XCTAssertEqual(f[0].note, 7.5); XCTAssertEqual(f[0].versions[0].format, "mkv")
        XCTAssertNil(f[1].note); XCTAssertNil(f[1].affiche); XCTAssertEqual(f[1].versions[0].format, "mp4")
        let s = try Lecture.series(json(#"[{"series_id":"8","name":"Ma Série","backdrop_path":["http://i.test/b.jpg"],"releaseDate":"2020-05-01","last_modified":"5"}]"#))
        XCTAssertEqual(s[0].fond, "http://i.test/b.jpg"); XCTAssertEqual(s[0].annee, 2020)
    }
    func testFiches() {
        let d = Lecture.details(reponse: json(#"{"info":{"plot":"P","cast":"A, B","duration":"01:53:00","backdrop_path":[],"youtube_trailer":"abc"},"movie_data":{"container_extension":"mkv"}}"#))
        XCTAssertEqual(d.duree, 6780); XCTAssertEqual(6780.dureeLisible, "1 h 53"); XCTAssertNil(d.fond); XCTAssertEqual(d.format, "mkv"); XCTAssertEqual(d.bandeAnnonce, "abc")
        XCTAssertEqual(Lecture.details(reponse: json(#"{"info":[]}"#)).resume, "")
        let s = Lecture.details(reponse: json(#"{"info":{},"episodes":{"2":[{"id":"21","episode_num":1,"title":"Ma série - S02E01 - Retour","info":[]}],"1":[{"id":"12","episode_num":"2","title":"Ma série S01E02"},{"id":"11","episode_num":1,"title":"Le début","container_extension":"mkv","info":{"duration_secs":3000}}]}}"#))
        XCTAssertEqual(s.episodes.map(\.id), [11, 12, 21]); XCTAssertEqual(s.episodes.map(\.titre), ["Le début", "Épisode 2", "Retour"]); XCTAssertEqual(s.saisons, [1, 2])
        XCTAssertEqual(Lecture.details(reponse: json(#"{"episodes":[[{"id":1,"season":1}],[{"id":2,"season":2}]]}"#)).saisons, [1, 2])
    }
    func testInfos() throws {
        let i = try Lecture.infos(json(#"{"user_info":{"auth":1,"status":"Active","exp_date":"1800000000","max_connections":"1","active_cons":0,"allowed_output_formats":["m3u8","ts"]}}"#))
        XCTAssertEqual(i.connexionsMax, 1); XCTAssertEqual(i.expiration, Date(timeIntervalSince1970: 1_800_000_000)); XCTAssertEqual(i.formats, ["m3u8", "ts"])
        XCTAssertThrowsError(try Lecture.infos(json(#"{"user_info":{"auth":0}}"#))) { XCTAssertEqual($0 as? ErreurAura, .identifiants) }
        XCTAssertThrowsError(try Lecture.infos(json(#"{"user_info":{"auth":1,"status":"Expired"}}"#))) { XCTAssertEqual($0 as? ErreurAura, .compteInactif("Expired")) }
    }
    func testGuide() {
        let t = Data("Journal de l'été".utf8).base64EncodedString()
        let l = Lecture.programmes(json(#"{"epg_listings":[{"title":"\#(t)","description":"","start_timestamp":"200","stop_timestamp":"300","has_archive":1,"start":"2026-01-01 10:00:00"},{"title":"Texte simple!","start_timestamp":100,"stop_timestamp":200},{"title":"x","start_timestamp":5,"stop_timestamp":5}]}"#))
        XCTAssertEqual(l.map(\.titre), ["Texte simple!", "Journal de l'été"]); XCTAssertEqual(l.map(\.rejouable), [false, true])
        XCTAssertEqual(l[1].avancement(a: Date(timeIntervalSince1970: 250)), 0.5)
    }
    func testRecherche() async throws {
        XCTAssertTrue("Ciné Comète 4K".correspond(a: "comete cine")); XCTAssertFalse("Ciné".correspond(a: "sport"))
        let v = try await vitrineDemo()
        XCTAssertTrue(v.chercher("les").films[0].titre.hasPrefix("Les "))
        XCTAssertEqual(v.chercher("neb").series.map(\.titre), ["Nébuleuse"]); let q = v.chercher("nebulause"); XCTAssertTrue(q.approche); XCTAssertEqual(q.series.first?.titre, "Nébuleuse"); XCTAssertTrue(v.chercher("  ").vide)
    }
    func vitrineDemo(_ masquees: Set<String> = []) async throws -> Vitrine {
        let s = SourceDemo()
        var c = Catalogue()
        let brutes = try await s.categories(.direct), f = Regroupement.fusionner(brutes)
        c.categoriesDirect = f.categories; c.categoriesFilms = try await s.categories(.films); c.categoriesSeries = try await s.categories(.series)
        c.postes = Poste.regrouper(try await s.chaines(), categories: Dictionary(uniqueKeysWithValues: brutes.map { ($0.id, $0.nom) }), vers: f.vers); c.films = try await s.films([]); c.series = try await s.series([])
        return Vitrine.preparer(c, masquees: masquees, adulte: false)
    }
    func testVitrine() async throws {
        let v = try await vitrineDemo()
        XCTAssertEqual(v.nbPostes, 15); XCTAssertEqual(v.nbFilms, 16); XCTAssertEqual(v.une.count, 7); XCTAssertEqual(v.posteParChaine[9001]?.id, 9002); XCTAssertEqual(v.direct[0].categorie.nom, "FR TNT (France)")
        XCTAssertEqual(v.filmsNotes.first?.note, 8.4)
        let m = try await vitrineDemo(["films:sf", "direct:gen"])
        XCTAssertFalse(m.films.contains { $0.id == "sf" }); XCTAssertEqual(m.direct.first?.id, "sport"); XCTAssertFalse(m.filmsRecents.contains { $0.categories.contains("sf") })
    }
    /// Un très gros abonnement doit rester instantané.
    func testVolume() {
        var c = Catalogue()
        c.categoriesFilms = (0..<200).map { Categorie(id: "\($0)", nom: "Rayon \($0)") }
        c.films = (0..<60_000).map { (i: Int) -> Film in
            let v = Version(id: i, nom: "FHD", langue: nil, poids: 3, format: "mp4", categorie: "\(i % 200)")
            return Film(titre: "Film numéro \(i)", cle: "film numero \(i)", annee: 2020, affiche: "http://i.test/\(i).jpg", note: Double(i % 100) / 10, ajout: i, tmdb: 0, versions: [v], bandeAnnonce: nil)
        }
        c.categoriesDirect = [Categorie(id: "d", nom: "Direct")]
        c.postes = (0..<8000).map { (i: Int) -> Poste in Poste(nom: i % 3 == 0 ? "Chaîne \(i) · AR" : "Chaîne \(i)", cle: "chaine \(i)", groupe: "\(i)", variantes: [Chaine(id: i, nom: "C\(i)", logo: nil, categorie: "d", guide: true, epg: "e\(i % 4000)")], categories: ["d"]) }
        XCTAssertFalse(c.postes[0].francais); XCTAssertTrue(c.postes[1].francais)
        let a = Date.now, v = Vitrine.preparer(c, masquees: [], adulte: false), b = Date.now
        XCTAssertEqual(v.nbFilms, 60_000); XCTAssertEqual(v.filmsRecents.first?.id, 59_999)
        XCTAssertEqual(v.chercher("numero 59999").films.first?.id, 59_999)
        XCTAssertLessThan(b.timeIntervalSince(a), 3)
        print("Volume : préparation \(b.timeIntervalSince(a)) s, recherche \(Date.now.timeIntervalSince(b)) s")
    }
    func testManifeste() {
        let base = URL(string: "http://s.test:80/live/u/p/42.m3u8?t=1")!
        let r = Manifeste.recrire("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"cle.bin\",IV=0x1\n#EXTINF:6,\n/hls/a.ts\r\nhttps://cdn.test/b.ts\n", base: base) { "R(\($0.absoluteString))" }
        XCTAssertEqual(r.components(separatedBy: "\n").filter { !$0.isEmpty }, ["#EXTM3U", "#EXT-X-KEY:METHOD=AES-128,URI=\"R(http://s.test:80/live/u/p/cle.bin)\",IV=0x1", "#EXTINF:6,", "R(http://s.test:80/hls/a.ts)", "R(https://cdn.test/b.ts)"])
        var g = Guichet(); let n = g.numero(base)
        XCTAssertEqual(g.numero(base), n); XCTAssertEqual(g.adresse(n), base); XCTAssertNil(g.adresse("devine")); XCTAssertEqual(Manifeste.chemin("j", n, base), "/j/\(n)/flux.m3u8")
        let vieux = g.numero(URL(string: "http://s.test/vieux.ts")!)
        for i in 0..<20_100 { _ = g.numero(URL(string: "http://s.test/\(i).ts")!); if i % 1000 == 0 { _ = g.adresse(n) } }
        XCTAssertNil(g.adresse(vieux), "les anciens morceaux sont oubliés"); XCTAssertEqual(g.adresse(n), base, "la liste en cours reste connue")
        XCTAssertTrue(Manifeste.commence(Data("#EXT".utf8))); XCTAssertTrue(Manifeste.commence(Data([0xEF, 0xBB, 0xBF]) + Data("\r\n#EXTM3U\n".utf8))); XCTAssertFalse(Manifeste.commence(Data(repeating: 0x47, count: 188)))
        for (h, oui) in [("192.168.1.20", true), ("10.0.0.4", true), ("172.20.1.1", true), ("127.0.0.1", true), ("::1", true), ("fe80::1%en0", true), ("::ffff:192.168.0.3", true), ("8.8.8.8", false), ("172.32.0.1", false), ("100.64.0.2", false), ("2a01:cb00::1", false), ("192.168.1", false), ("", false)] { XCTAssertEqual(Voisinage.admet(h), oui, h) }
    }
    func testCompteEtPersonnes() throws {
        XCTAssertThrowsError(try Lecture.chaines(json(#"{"user_info":{"auth":0}}"#))) { XCTAssertEqual($0 as? ErreurAura, .identifiants) }
        XCTAssertThrowsError(try Lecture.chaines(json(#"{"user_info":{"auth":1,"status":"Expired"}}"#))) { XCTAssertEqual($0 as? ErreurAura, .compteInactif("Expired")); XCTAssertTrue($0.localizedDescription.contains("terme")) }
        let f = Tmdb.fiche(json(#"{"recommendations":{"results":[{"id":7},{"id":7},{"id":9,"media_type":"tv"}]}}"#), serie: true); XCTAssertEqual(f.proches, [Tmdb.Ref(serie: true, id: 7), Tmdb.Ref(serie: true, id: 9)])
        let p = Tmdb.personnes(json(#"{"results":[{"id":1,"name":"Une Actrice","profile_path":"/a.jpg","known_for":[{"title":"Le Film"}]},{"id":2,"name":"Sans photo"}]}"#)); XCTAssertEqual(p.map(\.nom), ["Une Actrice"]); XCTAssertEqual(p[0].role, "Le Film")
    }
    func testFiltres() {
        func f(_ i: Int, _ a: Int?, _ n: Double?, _ p: Int) -> Oeuvre { .film(Film(titre: "F\(i)", cle: "f\(i)", annee: a, affiche: nil, note: n, ajout: 0, tmdb: 0, versions: [Version(id: i, nom: "", langue: nil, poids: p, format: "mp4", categorie: "")], bandeAnnonce: nil)) }
        let a = FiltreOeuvres.annee, l = [f(1, a + 1, 8, 4), f(2, a - 1, 7.5, 3), f(3, nil, 10, 4), f(4, a, 6, 3)]
        func ids(_ x: FiltreOeuvres) -> [String] { x.appliquer(l, vus: ["film-1"]).map(\.id) }
        XCTAssertEqual(ids([]).count, 4); XCTAssertEqual(ids(.nonVus), ["film-2", "film-3", "film-4"]); XCTAssertEqual(ids(.quatreK), ["film-1", "film-3"])
        XCTAssertEqual(ids(.recents), ["film-1", "film-4"]); XCTAssertEqual(ids(.notes), ["film-1", "film-2"]); XCTAssertEqual(ids([.nonVus, .quatreK]), ["film-3"])
    }
    func testPlanTele() {
        let s = SourceXtream(compte: compte), p = Poste.regrouper([Chaine(id: 1, nom: "Un FHD", logo: nil, categorie: ""), Chaine(id: 2, nom: "Un SD", logo: nil, categorie: "")], categories: [:], vers: [:])[0]
        let m = Media(id: "x", titre: "", sousTitre: "", image: nil, contexte: .poste(p), flux: p.variantes.flatMap { s.flux(.chaine($0)) })
        XCTAssertTrue(EnvoiTele.plan(m).allSatisfy(\.parIPhone), "sans réglage, les identifiants ne quittent pas l'iPhone"); XCTAssertEqual(EnvoiTele.plan(m).count, 2)
        let l = EnvoiTele.plan(m, direct: true)
        XCTAssertEqual(l.map(\.parIPhone), [false, true, false, true]); XCTAssertEqual(l.map(\.url.lastPathComponent), ["1.m3u8", "1.m3u8", "2.m3u8", "2.m3u8"])
        let v = Version(id: 3, nom: "", langue: nil, poids: 0, format: "mkv", categorie: "")
        let k = EnvoiTele.plan(Media(id: "f", titre: "", sousTitre: "", image: nil, contexte: .poste(p), flux: s.flux(.film(v))))
        XCTAssertEqual(k.map(\.type), ["application/x-mpegURL", "video/x-matroska"])
    }
    func testSoiree() {
        let f = ISO8601DateFormatter()
        // Quel que soit le fuseau : 21 h 15 en France, soit 20 h 15 en temps universel l'hiver.
        XCTAssertEqual(Date.soiree(f.date(from: "2026-12-25T15:00:00Z")!), f.date(from: "2026-12-25T20:15:00Z")!)
        XCTAssertEqual(Date.soiree(f.date(from: "2026-12-25T21:30:00Z")!), f.date(from: "2026-12-25T20:15:00Z")!)
        XCTAssertEqual(Date.soiree(f.date(from: "2026-12-25T22:59:00Z")!), f.date(from: "2026-12-26T20:15:00Z")!)
    }
    func testLibelles() {
        XCTAssertEqual(Regroupement.libelle("|FR| Aurore 1 4K HDR UHD (Version Longue)", 4), "4K · HDR")
        XCTAssertEqual(Regroupement.libelle("|FR| Aurore 1 FHD", 3), "Full HD"); XCTAssertEqual(Regroupement.libelle("Aurore 1 HD", 2), "HD"); XCTAssertEqual(Regroupement.libelle("Aurore", 0), "Standard")
    }
    func testTri() {
        let v = [("Zèbre", 5.0), ("Âme", 8.0), ("Le Bal", 9.9)].enumerated().map { i, x in Oeuvre.serie(Serie(titre: x.0, cle: x.0.pourIndex, annee: 2000 + i, affiche: nil, fond: nil, note: x.1, ajout: i, tmdb: 0, versions: [], resume: "", genre: "", distribution: "")) }
        XCTAssertEqual(TriOeuvres.titre.appliquer(v).map(\.titre), ["Âme", "Le Bal", "Zèbre"]); XCTAssertEqual(TriOeuvres.note.appliquer(v).first?.titre, "Âme"); XCTAssertEqual(TriOeuvres.annee.appliquer(v).first?.titre, "Le Bal")
    }
    func testDatesXmltv() {
        XCTAssertEqual(Xmltv.date("20261225201500 +0100"), 1798226100); XCTAssertEqual(Xmltv.date("20261225191500 +0000"), 1798226100); XCTAssertEqual(Xmltv.date("20261225141500 -0500"), 1798226100)
        XCTAssertEqual(Xmltv.date("20240229000000"), 1709164800); XCTAssertNil(Xmltv.date("pas une date"))
    }
    func testGuideLocal() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), x = d.appendingPathComponent("g.xml")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: d) }
        let xml = """
        <?xml version="1.0" encoding="utf-8"?><tv><channel id="TF1.fr"><display-name>TF1</display-name></channel>
        <programme start="20261225201500 +0100" stop="20261225230000 +0100" channel="TF1.fr"><title lang="fr">L'Été &amp; les autres</title><title lang="en">Summer</title><desc>Un résumé.</desc></programme>
        <programme start="20261225230000 +0100" stop="20261226003000 +0100" channel="TF1.fr"><title>Le grand match : Lyon</title></programme>
        <programme start="20261225200000 +0100" stop="20261225210000 +0100" channel="autre.de"><title>Nein</title></programme>
        <programme start="20270125200000 +0100" stop="20270125210000 +0100" channel="TF1.fr"><title>Trop loin</title></programme>
        <programme start="20261226003000 +0100" stop="20261226010000 +0100" channel="TF1.fr"><title>Coup
        """
        try Data(xml.utf8).write(to: x)
        let g = GuideLocal(dossier: d), t = Date(timeIntervalSince1970: 1798226100)
        XCTAssertNil(g.etat)
        XCTAssertEqual(g.remplir(x, canaux: ["tf1.fr"], de: t.addingTimeInterval(-3600), a: t.addingTimeInterval(3 * 86400)), 2)
        let l = g.programmes("tf1.fr", de: t.addingTimeInterval(60), a: t.addingTimeInterval(86400))
        XCTAssertEqual(l.map(\.titre), ["L'Été & les autres", "Le grand match : Lyon"]); XCTAssertEqual(l[0].resume, "Un résumé."); XCTAssertEqual(l[0].minutes, 165)
        XCTAssertEqual(g.chercher("ete", de: t).map(\.programme.titre), ["L'Été & les autres"]); XCTAssertEqual(g.chercher("lyon mat", de: t).first?.canal, "tf1.fr"); XCTAssertTrue(g.chercher("yon", de: t).isEmpty)
        // Une grille vide ne remplace pas la bonne.
        try Data("<tv></tv>".utf8).write(to: x)
        XCTAssertEqual(g.remplir(x, canaux: ["tf1.fr"], de: t, a: t.addingTimeInterval(86400)), 0); XCTAssertEqual(GuideLocal(dossier: d).etat?.nombre, 2)
    }
    func testDiffere() {
        let b = URL(string: "http://h.test/live/a/")!
        guard case .maitre(let m) = Differe.lire("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100\nbas.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=900,RESOLUTION=1x1\nhaut.m3u8?j=1\n", base: b) else { return XCTFail() }
        XCTAssertEqual(m.absoluteString, "http://h.test/live/a/haut.m3u8?j=1")
        guard case .impossible = Differe.lire("#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"a\",DEFAULT=YES,URI=\"son.m3u8\"\n#EXT-X-STREAM-INF:BANDWIDTH=9,AUDIO=\"a\"\nv.m3u8", base: b) else { return XCTFail() }
        guard case .liste(let l) = Differe.lire("#EXTM3U\r\n#EXT-X-TARGETDURATION:10\r\n#EXT-X-MEDIA-SEQUENCE:41\r\n#EXTINF:9.9,\r\n/hls/x_41.ts\r\n#EXT-X-DISCONTINUITY\r\n#EXT-X-KEY:METHOD=AES-128,URI=\"k.bin\"\r\n#EXTINF:10,\r\nx_42.ts\r\n", base: b) else { return XCTFail() }
        XCTAssertEqual(l.morceaux.map(\.numero), [41, 42]); XCTAssertEqual(l.morceaux[0].url.absoluteString, "http://h.test/hls/x_41.ts"); XCTAssertFalse(l.finie)
        let t = Differe.ecrire(l.morceaux, cible: l.cible, finie: true)
        XCTAssertTrue(t.contains("#EXTINF:9.900,\n0.ts\n#EXT-X-DISCONTINUITY\n#EXT-X-KEY:METHOD=AES-128,URI=\"http://h.test/live/a/k.bin\",IV=0x0000000000000000000000000000002a\n#EXTINF:10.000,\n1.ts\n#EXT-X-ENDLIST"), t)
    }
    func testSrt() {
        let l = Srt.lire(Data("\u{FEFF}1\r\n00:00:01,000 --> 00:00:02,500\r\n<i>Salut</i>\r\nça va ?\r\n2\r\n00:00:03,000 --> 00:00:04,000 X1:1\r\n{\\an8}Oui\r\n\r\n".utf8))
        XCTAssertEqual(l, [Replique(debut: 1, fin: 2.5, texte: "Salut\nça va ?"), Replique(debut: 3, fin: 4, texte: "Oui")])
        XCTAssertEqual(Srt.a(2, l), "Salut\nça va ?"); XCTAssertNil(Srt.a(2.7, l)); XCTAssertNil(Srt.a(0, l)); XCTAssertEqual(Srt.a(3.5, l), "Oui"); XCTAssertNil(Srt.a(1, []))
        XCTAssertEqual(Srt.lire("1\n00:00:01,0 --> 00:00:02,0\nété".data(using: .windowsCP1252)!).first?.texte, "été")
    }
    func testOpenSubtitles() {
        XCTAssertEqual(SousTitres.adresse(titre: "X", annee: 2020, tmdb: 1399, episode: (1, 2), langue: "fr").query, "episode_number=2&languages=fr&order_by=download_count&parent_tmdb_id=1399&season_number=1")
        XCTAssertEqual(SousTitres.adresse(titre: "Le Film", annee: 2020, tmdb: 0, episode: nil, langue: "fr").query, "languages=fr&order_by=download_count&query=le%20film&year=2020")
        let c = SousTitres.choix(json(#"{"data":[{"attributes":{"release":"A","language":"fr","ai_translated":true,"files":[{"file_id":1}]}},{"attributes":{"release":"B","language":"fr","download_count":9,"files":[{"file_id":2}]}},{"attributes":{"files":[]}}]}"#))
        XCTAssertEqual(c.map(\.id), [2, 1])
    }
    func testGenerique() {
        let l = Passage.lire(json(#"{"tvdb_id":1,"intro":[{"start_ms":133049,"end_ms":231064}],"recap":[{"start_ms":null,"end_ms":124651}],"credits":[{"start_ms":3240000,"end_ms":null}]}"#))
        XCTAssertEqual(l.map(\.genre), [.resume, .generique, .fin]); XCTAssertEqual(Passage.a(10, l, duree: 3300)?.genre, .resume); XCTAssertNil(Passage.a(128, l, duree: 3300)); XCTAssertEqual(Passage.a(3250, l, duree: 3300)?.genre, .fin)
        XCTAssertEqual(Passage.adresse(tmdb: 1405, saison: 1, episode: 2, duree: 3300).absoluteString, "https://api.theintrodb.org/v4/media?tmdb_id=1405&season=1&episode=2&duration_ms=3300000")
    }
    func testEchangeAuraTV() {
        let d = Data(#"{"format":"aura-tv-prefs","version":1,"date":5,"values":{"fav_live":{"t":"set","v":["12","7"]},"live_pause":{"t":"b","v":true},"aspect":{"t":"i","v":2},"pass":{"t":"s","v":"secret"},"q:vod:x":{"t":"s","v":"FHD"},"continue":{"t":"s","v":"{\"vod:5\":{\"p\":60000,\"d\":6000000,\"t\":1000,\"n\":\"Film\",\"i\":\"\",\"s\":\"\",\"x\":false},\"ep:3:9\":{\"p\":0,\"d\":0,\"t\":2000,\"n\":\"Série\",\"s\":\"S1 E2\",\"x\":true},\"ep:3:8\":{\"p\":5,\"d\":9,\"t\":1500}}"}}}"#.utf8)
        let v = Echange.lire(d)!
        XCTAssertNil(v["pass"]); XCTAssertEqual(v["live_pause"], .oui(true)); XCTAssertEqual(v["aspect"], .entier(2)); XCTAssertEqual(Echange.ensemble(v, "fav_live"), ["7", "12"])
        XCTAssertEqual(Echange.lire(Echange.ecrire(v)), v)
        let r = Echange.reprises(v); XCTAssertEqual(r.map(\.cle), ["ep:3:9", "ep:3:8", "vod:5"]); XCTAssertEqual(r[2].position, 60); XCTAssertTrue(r[0].suivant)
        // Une seule reprise par série, comme sur Aura TV.
        XCTAssertEqual(Echange.reprises(["continue": .texte(Echange.texte(r))]).map(\.cle), ["ep:3:9", "vod:5"])
        XCTAssertEqual(Echange.fusionner(ici: ["a", "b"], la: ["b", "c"], avant: nil), ["a", "b", "c"]); XCTAssertEqual(Echange.fusionner(ici: ["a", "n"], la: ["a", "b"], avant: ["a", "b", "c"]), ["a", "n"])
        XCTAssertEqual(Echange.reponse("GET /prefs?code=1234 HTTP/1.1", code: "1234"), 200); XCTAssertEqual(Echange.reponse("GET /prefs?code=1111 HTTP/1.1", code: "1234"), 403); XCTAssertEqual(Echange.reponse("GET /x", code: "1234"), 404)
        XCTAssertNil(Echange.lire(Data("{}".utf8)))
    }
}
