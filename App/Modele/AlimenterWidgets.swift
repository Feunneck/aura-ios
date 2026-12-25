import SwiftUI
import UIKit
import WidgetKit

/// Prépare ce que les widgets montrent, quelques secondes après un changement et seulement s'il y a du neuf.
@MainActor final class AlimenterWidgets {
    private let magasin: Magasin
    private var attente: Task<Void, Never>?
    private var dernier: ContenuWidgets?
    init(_ m: Magasin) { magasin = m }

    func prevoir() {
        attente?.cancel()
        attente = Task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { await alimenter() } }
    }
    func contenu() async -> ContenuWidgets {
        let v = magasin.vitrine
        func carte(_ o: Oeuvre) -> ContenuWidgets.Carte { .init(id: o.id, titre: o.titre, detail: o.annee.map(String.init) ?? "", image: o.affiche, graine: o.graine, lien: "aura://fiche/" + o.id) }
        var x = ContenuWidgets()
        x.films = v.filmsRecents.prefix(12).map { carte(.film($0)) }
        x.series = v.seriesRecentes.prefix(12).map { carte(.serie($0)) }
        x.reprendre = magasin.enCours.prefix(3).map { e in .init(id: e.id, titre: e.titre, detail: e.detail, image: e.image, graine: e.graine, avancement: e.avancement, lien: "aura://reprendre/" + e.oeuvre.id) }
        let favoris = magasin.postesFavoris.isEmpty ? magasin.postesRecents : magasin.postesFavoris
        for p in favoris.prefix(6) {
            let l = await magasin.programmesLocaux(p, de: .now, a: .now.addingTimeInterval(12 * 3600)) ?? magasin.programmesConnus(p)
            x.chaines.append(.init(id: p.id, nom: p.nom, image: p.logo, emissions: l.prefix(14).map { .init(titre: $0.titre, debut: $0.debut, fin: $0.fin) }, lien: "aura://chaine/\(p.id)"))
        }
        return x
    }
    func alimenter() async {
        await magasin.attendreTout()
        guard magasin.connecte, magasin.vitrine.numero > 0 || magasin.vitrine.nbPostes > 0, let dossier = ContenuWidgets.dossier else { return }
        let brut = await contenu()
        guard !Task.isCancelled, brut != dernier else { return }
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        var gardees = Set<String>(), manque = false
        // Une image par adresse, déjà réduite : un widget n'a droit qu'à une trentaine de mégaoctets.
        func image(_ s: String?, _ cote: CGFloat) async -> String? {
            guard let s, s.hasPrefix("http") else { return nil }
            var h: UInt64 = 5381
            for b in s.utf8 { h = h &* 33 &+ UInt64(b) }
            let nom = "i\(h)-\(Int(cote)).img", u = dossier.appending(path: nom)
            if !FileManager.default.fileExists(atPath: u.path) {
                guard let i = await Images.partage.charger(s, cote), let d = cote < 200 ? i.pngData() : i.jpegData(compressionQuality: 0.8), (try? d.write(to: u)) != nil else { manque = true; return nil }
            }
            gardees.insert(nom); return nom
        }
        func cartes(_ l: [ContenuWidgets.Carte]) async -> [ContenuWidgets.Carte] {
            var r: [ContenuWidgets.Carte] = []
            for c in l { r.append(.init(id: c.id, titre: c.titre, detail: c.detail, image: await image(c.image, 480), graine: c.graine, avancement: c.avancement, lien: c.lien)) }
            return r
        }
        var x = ContenuWidgets()
        x.films = await cartes(brut.films); x.series = await cartes(brut.series); x.reprendre = await cartes(brut.reprendre)
        for c in brut.chaines { x.chaines.append(.init(id: c.id, nom: c.nom, image: await image(c.image, 150), emissions: c.emissions, lien: c.lien)) }
        guard !Task.isCancelled, let d = try? JSONEncoder().encode(x), (try? d.write(to: dossier.appending(path: "contenu.json"), options: .atomic)) != nil else { return }
        // Une image manquante (réseau coupé) sera redemandée au prochain passage.
        dernier = manque ? nil : brut
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dossier.path)) ?? [] where f.hasSuffix(".img") && !gardees.contains(f) { try? FileManager.default.removeItem(at: dossier.appending(path: f)) }
        WidgetCenter.shared.reloadAllTimelines()
    }
    func vider() {
        attente?.cancel(); dernier = nil
        if let d = ContenuWidgets.dossier { try? FileManager.default.removeItem(at: d) }
        WidgetCenter.shared.reloadAllTimelines()
    }
}
