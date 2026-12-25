import Foundation
import Observation
import UserNotifications

/// Rappels d'émissions et de matchs : de simples notifications de l'iPhone, qui ouvrent la chaîne.
@MainActor @Observable
final class Rappels {
    struct Rappel: Identifiable, Hashable { let id: String; let titre: String; let detail: String; let chaque: Bool; let date: Date? }
    private(set) var liste: [Rappel] = []
    var refus = false
    private let centre = UNUserNotificationCenter.current()

    static func cle(_ p: Poste, _ d: Date) -> String { "rappel-\(p.groupe)-\(Int(d.timeIntervalSince1970))" }
    func existe(_ id: String) -> Bool { liste.contains { $0.id == id || $0.id == id + "-hebdo" } }

    func actualiser() async {
        let l = await centre.pendingNotificationRequests()
        liste = l.map { r in
            let t = r.trigger as? UNCalendarNotificationTrigger
            return Rappel(id: r.identifier, titre: r.content.title, detail: r.content.body, chaque: t?.repeats ?? false, date: t?.nextTriggerDate())
        }.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }
    /// Deux minutes avant. `chaque` : toutes les semaines, le même jour à la même heure.
    func ajouter(id: String, titre: String, detail: String, debut: Date, poste: Int?, match: String? = nil, chaque: Bool = false) async {
        guard (try? await centre.requestAuthorization(options: [.alert, .sound])) == true else { refus = true; return }
        let c = UNMutableNotificationContent()
        c.title = titre; c.body = detail; c.sound = .default
        var u: [String: Any] = [:]
        if let poste { u["poste"] = poste }
        if let match { u["match"] = match }
        c.userInfo = u
        let d = max(debut.addingTimeInterval(-120), .now.addingTimeInterval(5))
        // Une émission suit l'heure de Paris : un rappel hebdomadaire posé à l'étranger sonne juste une fois rentré.
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Paris")!
        var morceaux = cal.dateComponents(chaque ? [.weekday, .hour, .minute] : [.year, .month, .day, .hour, .minute, .second], from: d)
        morceaux.calendar = cal; morceaux.timeZone = cal.timeZone
        try? await centre.add(UNNotificationRequest(identifier: chaque ? id + "-hebdo" : id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: morceaux, repeats: chaque)))
        await actualiser()
    }
    func retirer(_ id: String) { centre.removePendingNotificationRequests(withIdentifiers: [id, id + "-hebdo"]); liste.removeAll { $0.id == id || $0.id == id + "-hebdo" } }
}
