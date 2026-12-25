import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

/// Le programme de plusieurs jours, gardé sur l'iPhone : rempli en une fois depuis la grille complète du fournisseur.
final class GuideLocal: @unchecked Sendable {
    struct Trouvaille: Hashable, Sendable { let canal: String; let programme: Programme }
    private let file = DispatchQueue(label: "io.aura.lecteur.guide")
    private let dossier: URL
    private var base: OpaquePointer?
    private static let texteCopie = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(dossier: URL) {
        self.dossier = dossier
        file.sync { ouvrir() }
    }
    deinit { sqlite3_close(base) }
    private var fichier: URL { dossier.appendingPathComponent("guide-1.sqlite") }
    private func ouvrir() {
        guard FileManager.default.fileExists(atPath: fichier.path) else { return }
        if sqlite3_open_v2(fichier.path, &base, SQLITE_OPEN_READONLY, nil) != SQLITE_OK { sqlite3_close(base); base = nil }
    }

    // MARK: lecture

    private func lignes(_ sql: String, _ valeurs: [Any]) -> [[String]] {
        guard let base else { return [] }
        var q: OpaquePointer?
        guard sqlite3_prepare_v2(base, sql, -1, &q, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(q) }
        for (i, v) in valeurs.enumerated() {
            if let n = v as? Int { sqlite3_bind_int64(q, Int32(i + 1), Int64(n)) } else { sqlite3_bind_text(q, Int32(i + 1), "\(v)", -1, Self.texteCopie) }
        }
        var r: [[String]] = []
        while sqlite3_step(q) == SQLITE_ROW { r.append((0..<sqlite3_column_count(q)).map { sqlite3_column_text(q, $0).map { String(cString: $0) } ?? "" }) }
        return r
    }
    private static func programme(_ l: [String]) -> Programme { Programme(titre: l[2], resume: l[3], debut: Date(timeIntervalSince1970: Double(l[0]) ?? 0), fin: Date(timeIntervalSince1970: Double(l[1]) ?? 0)) }

    func programmes(_ canal: String, de: Date, a: Date) -> [Programme] {
        file.sync { lignes("SELECT p.a, p.b, p.t, p.r FROM p JOIN canal ON canal.id = p.c WHERE canal.nom = ? AND p.b > ? AND p.a < ? ORDER BY p.a", [canal, Int(de.timeIntervalSince1970), Int(a.timeIntervalSince1970)]).map(Self.programme) }
    }
    /// Tous les mots, dans n'importe quel ordre ; ce qui passe bientôt d'abord.
    func chercher(_ texte: String, de: Date, max: Int = 200) -> [Trouvaille] {
        let mots = texte.pourIndex.split(separator: " ").map(String.init)
        guard mots.joined().count >= 3 else { return [] }
        let test = mots.map { _ in "p.n LIKE ?" }.joined(separator: " AND ")
        return file.sync {
            lignes("SELECT p.a, p.b, p.t, p.r, canal.nom FROM p JOIN canal ON canal.id = p.c WHERE \(test) AND p.b > ? ORDER BY p.a LIMIT ?", mots.map { "% \($0)%" } + [Int(de.timeIntervalSince1970), max] as [Any])
                .map { Trouvaille(canal: $0[4], programme: Self.programme($0)) }
        }
    }
    /// Date de remplissage, dernier programme connu et nombre de programmes.
    var etat: (date: Date, fin: Date, nombre: Int)? {
        file.sync {
            guard let l = lignes("SELECT date, fin, nombre FROM etat", []).first, let d = Double(l[0]), let f = Double(l[1]), let n = Int(l[2]) else { return nil }
            return (Date(timeIntervalSince1970: d), Date(timeIntervalSince1970: f), n)
        }
    }
    func vider() { file.sync { sqlite3_close(base); base = nil; try? FileManager.default.removeItem(at: fichier) } }

    // MARK: remplissage

    /// Lit la grille au fil de l'eau : un fichier de 200 Mo ne passe jamais entier en mémoire.
    /// Rend le nombre de programmes gardés ; en dessous de 1, l'ancien guide reste en place.
    func remplir(_ source: URL, canaux: Set<String>, de: Date, a: Date) -> Int {
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let neuf = dossier.appendingPathComponent("guide-neuf.sqlite")
        try? FileManager.default.removeItem(at: neuf)
        var b: OpaquePointer?
        guard sqlite3_open(neuf.path, &b) == SQLITE_OK, let flux = InputStream(url: source) else { sqlite3_close(b); return 0 }
        func faire(_ s: String) { sqlite3_exec(b, s, nil, nil, nil) }
        faire("PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; CREATE TABLE canal(id INTEGER PRIMARY KEY, nom TEXT UNIQUE); CREATE TABLE p(c INTEGER, a INTEGER, b INTEGER, t TEXT, r TEXT, n TEXT, PRIMARY KEY(c, a)) WITHOUT ROWID; CREATE TABLE etat(date INTEGER, fin INTEGER, nombre INTEGER); BEGIN;")
        var q: OpaquePointer?
        sqlite3_prepare_v2(b, "INSERT OR IGNORE INTO p VALUES(?, ?, ?, ?, ?, ?)", -1, &q, nil)
        var ids: [String: Int64] = [:], nombre = 0, fin = 0
        let lecteur = Xmltv(canaux: canaux, de: Int(de.timeIntervalSince1970), a: Int(a.timeIntervalSince1970)) { canal, debut, stop, titre, resume in
            let id = ids[canal] ?? Int64(ids.count + 1)
            if ids[canal] == nil { ids[canal] = id }
            sqlite3_bind_int64(q, 1, id); sqlite3_bind_int64(q, 2, Int64(debut)); sqlite3_bind_int64(q, 3, Int64(stop))
            sqlite3_bind_text(q, 4, titre, -1, Self.texteCopie); sqlite3_bind_text(q, 5, resume, -1, Self.texteCopie); sqlite3_bind_text(q, 6, " " + titre.pourIndex, -1, Self.texteCopie)
            if sqlite3_step(q) == SQLITE_DONE, sqlite3_changes(b) > 0 { nombre += 1; fin = max(fin, stop) }
            sqlite3_reset(q)
        }
        lecteur.lire(flux)
        sqlite3_finalize(q)
        sqlite3_prepare_v2(b, "INSERT INTO canal VALUES(?, ?)", -1, &q, nil)
        for (n, i) in ids { sqlite3_bind_int64(q, 1, i); sqlite3_bind_text(q, 2, n, -1, Self.texteCopie); sqlite3_step(q); sqlite3_reset(q) }
        sqlite3_finalize(q)
        faire("INSERT INTO etat VALUES(\(Int(Date().timeIntervalSince1970)), \(fin), \(nombre)); COMMIT;")
        sqlite3_close(b)
        guard nombre > 0 else { try? FileManager.default.removeItem(at: neuf); return 0 }
        file.sync {
            sqlite3_close(base); base = nil
            try? FileManager.default.removeItem(at: fichier)
            try? FileManager.default.moveItem(at: neuf, to: fichier)
            ouvrir()
        }
        return nombre
    }
}

/// Lecture au fil de l'eau du format XMLTV, limitée aux chaînes et aux jours voulus.
final class Xmltv: NSObject, XMLParserDelegate {
    private let canaux: Set<String>, de: Int, a: Int
    private let garder: (String, Int, Int, String, String) -> Void
    private var canal = "", debut = 0, fin = 0, titre = "", resume = "", dans = 0
    init(canaux: Set<String>, de: Int, a: Int, garder: @escaping (String, Int, Int, String, String) -> Void) { self.canaux = canaux; self.de = de; self.a = a; self.garder = garder }

    func lire(_ flux: InputStream) {
        let p = XMLParser(stream: flux)
        p.delegate = self
        // Une fin de fichier abîmée ne fait pas perdre ce qui a déjà été lu.
        _ = p.parse()
    }
    func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes d: [String: String] = [:]) {
        switch e {
        case "programme":
            canal = ""
            let c = (d["channel"] ?? "").lowercased()
            guard canaux.contains(c), let x = Self.date(d["start"] ?? ""), let y = Self.date(d["stop"] ?? ""), y > x, y > de, x < a else { return }
            canal = c; debut = x; fin = y; titre = ""; resume = ""
        case "title": dans = canal.isEmpty || !titre.isEmpty ? 0 : 1
        case "desc": dans = canal.isEmpty || !resume.isEmpty ? 0 : 2
        default: dans = 0
        }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { if dans == 1 { titre += s } else if dans == 2, resume.utf8.count < 600 { resume += s } }
    func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
        dans = 0
        guard e == "programme", !canal.isEmpty else { return }
        let t = titre.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { garder(canal, debut, fin, t, String(resume.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))) }
        canal = ""
    }
    /// « 20261225201500 +0100 » en secondes, sans passer par un formateur : il y en a des centaines de milliers.
    static func date(_ s: String) -> Int? {
        let u = Array(s.utf8)
        guard u.count >= 14, u[0..<14].allSatisfy({ (48...57).contains($0) }) else { return nil }
        func n(_ i: Int, _ l: Int) -> Int { u[i..<(i + l)].reduce(0) { $0 * 10 + Int($1 - 48) } }
        let mois = n(4, 2), an = n(0, 4) - (mois <= 2 ? 1 : 0), jour = n(6, 2)
        guard (1...12).contains(mois), (1...31).contains(jour) else { return nil }
        let ere = an / 400, dansEre = an - ere * 400, rang = (153 * (mois + (mois > 2 ? -3 : 9)) + 2) / 5 + jour - 1
        let jours = ere * 146_097 + dansEre * 365 + dansEre / 4 - dansEre / 100 + rang - 719_468
        var t = jours * 86400 + n(8, 2) * 3600 + n(10, 2) * 60 + n(12, 2)
        if u.count >= 20, u[15] == 43 || u[15] == 45, u[16..<20].allSatisfy({ (48...57).contains($0) }) { t -= (n(16, 2) * 3600 + n(18, 2) * 60) * (u[15] == 45 ? -1 : 1) }
        return t
    }
}
