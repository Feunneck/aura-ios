import XCTest

final class ParcoursTests: XCTestCase {
    func photo(_ nom: String) { try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/captures/\(nom).png")) }
    override func setUp() { continueAfterFailure = false; try? FileManager.default.createDirectory(atPath: "/tmp/captures", withIntermediateDirectories: true) }
    @MainActor func ouvrir(_ plus: [String] = []) -> XCUIApplication { let a = XCUIApplication(); a.launchArguments = ["-demo", "-commandes"] + plus; a.launch(); return a }
    /// Ferme le lecteur, puis le mini-lecteur qui a pris la suite.
    @MainActor func arreter(_ a: XCUIApplication) {
        a.buttons["fermer"].firstMatch.tap()
        XCTAssertTrue(a.buttons["mini-fermer"].waitForExistence(timeout: 8)); sleep(1); a.buttons["mini-fermer"].tap(); sleep(2)
    }
    @MainActor func onglet(_ a: XCUIApplication, _ n: String) {
        // En défilant, la barre d'onglets se réduit : un petit geste vers le bas la redéploie.
        if !a.tabBars.buttons[n].firstMatch.exists { a.swipeDown(); sleep(1) }
        a.tabBars.buttons[n].firstMatch.tap(); sleep(2)
    }

    @MainActor func test1Connexion() {
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.buttons["connexion"].waitForExistence(timeout: 40)); XCTAssertFalse(app.buttons["connexion"].isEnabled); photo("01-connexion")
    }
    @MainActor func test2Direct() {
        let app = ouvrir()
        XCTAssertTrue(app.buttons["une-film-100"].waitForExistence(timeout: 40)); sleep(2); photo("02-accueil")
        app.swipeUp(); sleep(1); photo("03-accueil-bas")
        onglet(app, "Direct"); photo("04-direct")
        app.buttons["chaine-9002"].firstMatch.tap()
        XCTAssertTrue(app.buttons["fermer"].waitForExistence(timeout: 10)); sleep(10)
        // Le tout premier flux de la machine de test est parfois lent.
        for _ in 0..<25 where !app.buttons["lecture-pause"].isEnabled { sleep(1) }; sleep(2); photo("05-chaine")
        XCTAssertTrue(app.buttons["lecture-pause"].isEnabled, "La vidéo ne démarre pas")
        reveiller(app, "qualite"); app.buttons["qualite"].firstMatch.tap(); sleep(1); photo("05b-qualites")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'HD'")).firstMatch.tap(); sleep(9); XCTAssertTrue(app.buttons["lecture-pause"].isEnabled, "Changer de qualité coupe la lecture")
        // Pause du direct : la suite s'enregistre, puis reprend au même endroit.
        app.buttons["lecture-pause"].tap(); sleep(7); photo("25-direct-pause")
        app.buttons["lecture-pause"].tap(); sleep(9); photo("26-direct-differe")
        XCTAssertTrue(app.buttons["revenir"].exists, "Le différé ne démarre pas"); XCTAssertTrue(app.buttons["lecture-pause"].isEnabled)
        reveiller(app, "revenir"); app.buttons["revenir"].tap(); sleep(8); XCTAssertFalse(app.buttons["revenir"].exists)
        reveiller(app, "Plein écran"); app.buttons["Plein écran"].tap(); sleep(2); photo("06-chaine-large")
        reveiller(app, "liste-chaines"); app.buttons["liste-chaines"].tap(); sleep(2); photo("37-liste-rapide")
        app.buttons["Fermer la liste"].tap(); sleep(1)
        // Fermer réduit : la vidéo continue au-dessus des onglets, d'un onglet à l'autre.
        app.buttons["fermer"].tap(); XCTAssertTrue(app.buttons["mini-pause"].waitForExistence(timeout: 8)); sleep(3); photo("38-mini")
        XCTAssertTrue(app.buttons["mini-pause"].isEnabled, "Le mini-lecteur ne joue pas")
        onglet(app, "Films"); photo("39-mini-films"); XCTAssertTrue(app.buttons["mini-pause"].isEnabled)
        app.buttons["mini-ouvrir"].tap(); XCTAssertTrue(app.buttons["fermer"].waitForExistence(timeout: 8)); sleep(2); photo("40-rouvert")
        app.buttons["fermer"].tap(); XCTAssertTrue(app.buttons["mini-fermer"].waitForExistence(timeout: 8)); sleep(1)
        // Toucher la chaîne déjà en cours l'agrandit.
        onglet(app, "Direct"); app.buttons["chaine-9002"].firstMatch.tap(); XCTAssertTrue(app.buttons["fermer"].waitForExistence(timeout: 8)); XCTAssertTrue(app.buttons["lecture-pause"].isEnabled, "La chaîne a été relancée")
        app.buttons["fermer"].tap(); let mini = app.buttons["mini-ouvrir"]; XCTAssertTrue(mini.waitForExistence(timeout: 8)); sleep(1)
        // Glisser vers le bas l'arrête, sans rouvrir le lecteur.
        let d = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)); d.press(forDuration: 0.05, thenDragTo: d.withOffset(CGVector(dx: 0, dy: 75))); sleep(2)
        XCTAssertFalse(app.buttons["mini-pause"].exists, "Glisser ne l'arrête pas"); XCTAssertFalse(app.buttons["fermer"].exists, "Le lecteur se rouvre tout seul")
        app.buttons["Programme de Aurore 1"].firstMatch.tap(); sleep(2); photo("07-programme")
        app.buttons["fermer-fiche"].firstMatch.tap(); sleep(2); XCTAssertFalse(app.buttons["fermer-fiche"].exists)
        sleep(1); app.buttons["vue-Guide"].firstMatch.tap(); sleep(3); photo("21-guide"); XCTAssertTrue(app.buttons["vue-Guide"].firstMatch.isSelected, "Le guide ne s'ouvre pas")
        app.buttons["toutes"].firstMatch.tap(); sleep(2); photo("44-categories"); app.buttons["Fermer"].firstMatch.tap(); sleep(1)
        app.buttons["vue-Sport"].firstMatch.tap(); sleep(3); photo("22-sport")
        app.buttons["match-d2"].firstMatch.tap(); sleep(2); photo("23-match")
    }
    @MainActor func test3Films() {
        let app = ouvrir(); XCTAssertTrue(app.buttons["une-film-100"].waitForExistence(timeout: 40))
        onglet(app, "Films"); photo("08-films")
        let genre = app.buttons["Science-fiction"].firstMatch
        if genre.frame.midX > app.windows.firstMatch.frame.width - 60 { app.buttons["Aventure"].firstMatch.swipeLeft(); sleep(1) }; genre.tap(); sleep(2); photo("42-filtre-centre")
        XCTAssertLessThan(abs(genre.frame.midX - app.windows.firstMatch.frame.midX), 45, "Le filtre choisi n'est pas au milieu")
        app.buttons["trier"].firstMatch.tap(); sleep(1); photo("45-filtres"); app.buttons["Notés 7 et plus"].firstMatch.tap(); sleep(1); app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7)).tap(); sleep(1); photo("46-filtre-actif"); XCTAssertTrue(app.buttons["Tout afficher"].firstMatch.exists, "Le filtre ne s'applique pas")
        app.swipeDown(); app.buttons["Aventure"].firstMatch.tap(); sleep(1); if app.buttons["À la une"].firstMatch.isHittable == false { app.buttons["Catalogue"].firstMatch.tap(); sleep(1) }; app.buttons["À la une"].firstMatch.tap(); sleep(2)
        app.buttons["film-101"].firstMatch.tap(); XCTAssertTrue(app.staticTexts["titre-fiche"].waitForExistence(timeout: 10)); sleep(2); photo("09-film"); app.buttons["vu"].firstMatch.tap(); sleep(1); photo("51-film-vu"); XCTAssertTrue(app.buttons["Revoir"].firstMatch.exists || app.buttons["lecture"].firstMatch.label.contains("Revoir")); app.buttons["vu"].firstMatch.tap(); sleep(1)
        app.buttons["lecture"].tap(); XCTAssertTrue(app.buttons["fermer"].waitForExistence(timeout: 10)); sleep(14); photo("10-film-lecture"); XCTAssertGreaterThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height, "Le film ne passe pas en largeur")
        XCTAssertTrue(app.buttons["lecture-pause"].isEnabled, "Le film ne démarre pas")
        for _ in 0..<5 { app.buttons["Avancer de 10 secondes"].tap() }; sleep(4)
        arreter(app); photo("11-film-reprise")
        onglet(app, "Accueil"); app.swipeUp(); sleep(1); photo("12-reprendre")
        XCTAssertTrue(app.buttons["reprendre"].firstMatch.exists)
    }
    /// Sur une machine lente, les commandes du lecteur s'effacent avant l'appui : on les rappelle.
    @MainActor private func reveiller(_ app: XCUIApplication, _ id: String) {
        for _ in 0..<3 where !app.buttons[id].firstMatch.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap(); sleep(1) }
    }
    @MainActor func test4Series() {
        let app = ouvrir(); XCTAssertTrue(app.buttons["une-film-100"].waitForExistence(timeout: 40))
        onglet(app, "Séries"); app.buttons["serie-500"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["titre-fiche"].waitForExistence(timeout: 10)); sleep(2); photo("13-serie")
        app.buttons["lecture"].firstMatch.tap(); XCTAssertTrue(app.buttons["passer"].waitForExistence(timeout: 25)); photo("27-generique")
        app.buttons["Options"].firstMatch.tap(); app.buttons["Chercher des sous-titres"].firstMatch.tap(); sleep(2)
        // Le premier appui tombe parfois pendant l'ouverture du menu.
        if !app.staticTexts["Démonstration.FR"].firstMatch.exists, app.buttons["Chercher des sous-titres"].firstMatch.exists { app.buttons["Chercher des sous-titres"].firstMatch.tap(); sleep(2) }
        photo("28-sous-titres")
        app.staticTexts["Démonstration.FR"].firstMatch.tap(); sleep(3); photo("29-sous-titres-poses")
        arreter(app)
        app.buttons["saison-entiere"].firstMatch.tap(); sleep(1); photo("50-saison"); XCTAssertTrue(app.buttons["Télécharger"].firstMatch.exists, "La saison ne se télécharge pas"); app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap(); sleep(1)
        app.swipeUp(); sleep(1); photo("14-episodes")
        onglet(app, "Accueil"); app.buttons["Téléchargements"].firstMatch.tap(); sleep(2); photo("30-telechargements"); app.navigationBars.buttons.firstMatch.tap(); sleep(1)
        app.buttons["Réglages"].firstMatch.tap(); sleep(2)
        app.buttons["Widgets de l'écran d'accueil"].firstMatch.tap(); sleep(2); photo("31-widgets"); app.swipeUp(); sleep(1); photo("32-widgets-bas"); app.navigationBars.buttons.firstMatch.tap(); sleep(1)
        app.buttons["Échanger avec Aura TV"].firstMatch.tap(); sleep(2); photo("33-echange"); app.navigationBars.buttons.firstMatch.tap(); sleep(1); photo("15-reglages"); app.swipeUp(); app.swipeUp(); sleep(1); if app.buttons["sauvegarde-complete"].firstMatch.isHittable { app.buttons["sauvegarde-complete"].firstMatch.tap(); sleep(2); photo("43-sauvegarde"); app.buttons["Fermer"].firstMatch.tap(); sleep(1) }; app.swipeDown(); app.swipeDown(); sleep(1); app.buttons["Rangées de l'accueil"].firstMatch.tap(); sleep(1); photo("24-rangees")
        onglet(app, "Recherche")
        let c = app.searchFields.firstMatch; if !c.waitForExistence(timeout: 3) { app.tabBars.buttons["Recherche"].firstMatch.tap() }
        c.tap(); c.typeText("les"); sleep(2); photo("16-recherche"); app.buttons["vue-Films"].firstMatch.tap(); sleep(2); photo("47-recherche-films"); app.buttons["vue-Tout"].firstMatch.tap(); sleep(1); c.tap(); c.typeText(" bat"); sleep(3); photo("34-emissions")
    }
    @MainActor func test5VLC() {
        let app = ouvrir(["-vlc"]); XCTAssertTrue(app.buttons["une-film-100"].waitForExistence(timeout: 40))
        onglet(app, "Films"); app.buttons["film-101"].firstMatch.tap(); XCTAssertTrue(app.buttons["lecture"].waitForExistence(timeout: 10)); sleep(1)
        app.buttons["lecture"].tap(); XCTAssertTrue(app.buttons["fermer"].waitForExistence(timeout: 10)); sleep(16); photo("17-vlc")
        XCTAssertTrue(app.buttons["lecture-pause"].isEnabled, "VLC ne démarre pas")
        app.buttons["Avancer de 10 secondes"].tap(); sleep(3); photo("18-vlc-avance")
        app.buttons["fermer"].tap(); XCTAssertTrue(app.buttons["mini-fermer"].waitForExistence(timeout: 8)); sleep(3); photo("41-mini-vlc"); app.buttons["mini-fermer"].tap(); XCTAssertTrue(app.staticTexts["titre-fiche"].waitForExistence(timeout: 10))
    }
    /// Une chaîne dont le lecteur d'Apple ne joue que le son : VLC doit prendre la suite tout seul.
    @MainActor func test7Noir() {
        let app = ouvrir(["-noir"]); XCTAssertTrue(app.buttons["une-film-100"].waitForExistence(timeout: 40))
        onglet(app, "Direct"); app.buttons["chaine-9002"].firstMatch.tap()
        XCTAssertTrue(app.buttons["fermer"].waitForExistence(timeout: 10)); sleep(24); photo("35-noir")
        app.buttons["Options"].firstMatch.tap(); app.buttons["Infos de lecture"].firstMatch.tap(); sleep(2); photo("36-infos")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'VLC' AND label CONTAINS 'image affichée'")).firstMatch.exists, "VLC n'a pas pris la suite")
    }
    @MainActor func test8HorsLigne() {
        let app = ouvrir(["-horsligne"]); XCTAssertTrue(app.buttons["une-film-100"].waitForExistence(timeout: 40)); sleep(2); photo("48-hors-ligne")
        XCTAssertTrue(app.buttons["hors-ligne"].exists); onglet(app, "Direct"); photo("49-direct-hors-ligne")
    }
    @MainActor func test6Tele() {
        let app = ouvrir(["-tele"]); XCTAssertTrue(app.buttons["Réduire"].waitForExistence(timeout: 40)); sleep(2); photo("19-tele")
        app.buttons["Réduire"].tap(); sleep(2); photo("20-barre-tele")
        // La télécommande de l'écran verrouillé, dans l'îlot puis dans le centre de notifications.
        XCUIDevice.shared.press(.home); sleep(3); photo("52-ilot")
        let accueil = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        accueil.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.005)).press(forDuration: 0.1, thenDragTo: accueil.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8))); sleep(3); photo("53-ecran-verrouille")
    }
}
