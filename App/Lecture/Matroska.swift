import Foundation
#if canImport(Glibc)
import Glibc
#endif

/// Lit un fichier MKV déjà sur l'iPhone, sans le charger en mémoire : ses pistes, son index et ses images.
final class Matroska: @unchecked Sendable {
    struct Piste: Sendable {
        var numero = 0, genre = 0, codec = "", prive = Data(), langue = "", nom = ""
        var defaut = true, force = false, lisible = true
        var largeur = 0, hauteur = 0, frequence = 8000.0, canaux = 1
        /// Durée d'une image en nanosecondes, si le fichier la donne.
        var duree = 0
        /// Octets communs retirés de chaque image par certains outils, à remettre devant.
        var entete = Data()
    }
    struct Bloc { let piste: Int, temps: Int64, cle: Bool, images: [Range<Int>], duree: Int64? }

    private let base: UnsafeRawPointer
    let taille: Int
    private var debut = 0
    /// Nanosecondes par unité de temps du fichier.
    private(set) var echelle: Int64 = 1_000_000
    private(set) var duree = 0.0
    private(set) var pistes: [Piste] = []
    /// Images complètes de la vidéo : instant et position de leur groupe.
    private(set) var reperes: [(temps: Int64, groupe: Int)] = []
    private var premierGroupe = 0
    /// Au-delà d'une semaine, l'heure vient d'un fichier abîmé.
    private static let maximum = 600_000.0
    private func plausible(_ t: Int64) -> Bool { abs(secondes(t)) < Self.maximum }

    var video: Piste? { pistes.first { $0.genre == 1 && $0.lisible } }
    var sons: [Piste] { pistes.filter { $0.genre == 2 && $0.lisible } }
    var textes: [Piste] { pistes.filter { $0.genre == 17 && $0.lisible && $0.codec.hasPrefix("S_TEXT/") } }
    func secondes(_ t: Int64) -> Double { Double(t) * Double(echelle) / 1e9 }

    init?(_ u: URL) {
        let f = open(u.path, O_RDONLY)
        guard f >= 0 else { return nil }
        defer { close(f) }
        let n = Int(lseek(f, 0, SEEK_END))
        guard n > 64, let p = mmap(nil, n, PROT_READ, MAP_PRIVATE, f, 0), p != MAP_FAILED else { return nil }
        base = UnsafeRawPointer(p); taille = n
        guard entier(0, 4) == 0x1A45DFA3, ouvrir(), !pistes.isEmpty else { return nil }
    }
    deinit { munmap(UnsafeMutableRawPointer(mutating: base), taille) }

    // MARK: octets

    private func octet(_ i: Int) -> UInt8 { i >= 0 && i < taille ? base.load(fromByteOffset: i, as: UInt8.self) : 0 }
    private func entier(_ i: Int, _ n: Int) -> UInt64 { var v: UInt64 = 0; for k in 0..<min(n, 8) { v = v << 8 | UInt64(octet(i + k)) }; return v }
    private func reel(_ i: Int, _ n: Int) -> Double { n == 4 ? Double(Float(bitPattern: UInt32(entier(i, 4)))) : n == 8 ? Double(bitPattern: entier(i, 8)) : 0 }
    private func texte(_ r: Range<Int>) -> String { String(decoding: octets(r).prefix { $0 != 0 }, as: UTF8.self) }
    func octets(_ r: Range<Int>) -> Data { r.lowerBound >= 0 && r.upperBound <= taille ? Data(bytes: base + r.lowerBound, count: r.count) : Data() }
    /// Nombre à longueur variable ; `brut` garde le bit de longueur, comme pour les identifiants.
    private func nombre(_ i: Int, brut: Bool = false) -> (Int, Int)? {
        let o = octet(i)
        guard i < taille, o != 0 else { return nil }
        let n = o.leadingZeroBitCount + 1
        guard i + n <= taille, !brut || n <= 4 else { return nil }
        let v = entier(i, n)
        if brut { return (Int(v), n) }
        let masque: UInt64 = (1 << UInt64(7 * n)) - 1
        // Que des uns : longueur inconnue, l'élément va jusqu'au suivant de même rang.
        return (v & masque == masque ? -1 : Int(v & masque), n)
    }
    private struct Element { let id: Int, corps: Int, fin: Int, inconnue: Bool }
    private func element(_ i: Int, _ limite: Int) -> Element? {
        guard i < limite, let (id, a) = nombre(i, brut: true), let (l, b) = nombre(i + a) else { return nil }
        let c = i + a + b
        guard c <= limite else { return nil }
        return Element(id: id, corps: c, fin: l < 0 || l > limite - c ? limite : c + l, inconnue: l < 0)
    }
    private func enfants(_ a: Int, _ b: Int, _ f: (Element) -> Bool) {
        var i = a
        while let e = element(i, b) { guard f(e), e.fin > i else { return }; i = e.fin }
    }
    private func valeur(_ e: Element) -> Int { Int(truncatingIfNeeded: entier(e.corps, e.fin - e.corps)) }

    // MARK: en-tête

    private func ouvrir() -> Bool {
        guard let t = element(0, taille), let s = element(t.fin, taille), s.id == 0x18538067 else { return false }
        debut = s.corps
        var index = 0, i = s.corps
        while let e = element(i, taille), e.id != 0x1F43B675 { lire(e, &index); i = e.fin }
        premierGroupe = i
        guard element(i, taille)?.id == 0x1F43B675 else { return false }
        if reperes.isEmpty, index > 0, let e = element(debut + index, taille), e.id == 0x1C53BB6B { lireIndex(e) }
        reperes.sort { $0.temps < $1.temps }
        return true
    }
    private func lire(_ e: Element, _ index: inout Int) {
        switch e.id {
        case 0x114D9B74: // table des matières
            var trouve = 0
            enfants(e.corps, e.fin) { s in
                var id = 0, place = 0
                enfants(s.corps, s.fin) { x in if x.id == 0x53AB { id = valeur(x) } else if x.id == 0x53AC { place = valeur(x) }; return true }
                if id == 0x1C53BB6B { trouve = place }
                return true
            }
            if trouve > 0, trouve < taille - debut { index = trouve }
        case 0x1549A966:
            var d = 0.0
            enfants(e.corps, e.fin) { x in if x.id == 0x2AD7B1 { echelle = max(1, Int64(valeur(x))) } else if x.id == 0x4489 { d = reel(x.corps, x.fin - x.corps) }; return true }
            duree = d * Double(echelle) / 1e9
            if !duree.isFinite || duree < 0 || duree > Self.maximum { duree = 0 }
        case 0x1654AE6B: enfants(e.corps, e.fin) { x in if x.id == 0xAE { pistes.append(piste(x)) }; return true }
        case 0x1C53BB6B: lireIndex(e)
        default: break
        }
    }
    private func piste(_ e: Element) -> Piste {
        var p = Piste(); p.langue = "eng"
        enfants(e.corps, e.fin) { x in
            switch x.id {
            case 0xD7: p.numero = valeur(x)
            case 0x83: p.genre = valeur(x)
            case 0x86: p.codec = texte(x.corps..<x.fin)
            case 0x63A2: p.prive = octets(x.corps..<x.fin)
            case 0x22B59C: p.langue = texte(x.corps..<x.fin)
            case 0x536E: p.nom = texte(x.corps..<x.fin)
            case 0x88: p.defaut = valeur(x) != 0
            case 0x55AA: p.force = valeur(x) != 0
            case 0x23E383: p.duree = valeur(x)
            case 0xE0: enfants(x.corps, x.fin) { v in if v.id == 0xB0 { p.largeur = valeur(v) } else if v.id == 0xBA { p.hauteur = valeur(v) }; return true }
            case 0xE1: enfants(x.corps, x.fin) { v in if v.id == 0xB5 { p.frequence = reel(v.corps, v.fin - v.corps) } else if v.id == 0x9F { p.canaux = valeur(v) }; return true }
            case 0x6D80:
                enfants(x.corps, x.fin) { c in
                    enfants(c.corps, c.fin) { y in
                        // Chiffré ou compressé autrement : hors de portée ici.
                        guard y.id == 0x5034 else { if y.id == 0x5035 { p.lisible = false }; return true }
                        var methode = 0, reste = Data()
                        enfants(y.corps, y.fin) { z in if z.id == 0x4254 { methode = valeur(z) } else if z.id == 0x4255 { reste = octets(z.corps..<z.fin) }; return true }
                        if methode == 3 { p.entete = reste } else { p.lisible = false }
                        return true
                    }
                    return true
                }
            default: break
            }
            return true
        }
        p.canaux = max(1, min(8, p.canaux)); p.largeur = max(0, min(16_384, p.largeur)); p.hauteur = max(0, min(16_384, p.hauteur)); p.duree = max(0, min(1_000_000_000, p.duree))
        if p.genre == 2, !(8000...192_000).contains(p.frequence) { p.lisible = false }
        return p
    }
    private func lireIndex(_ e: Element) {
        let v = video?.numero
        enfants(e.corps, e.fin) { c in
            var t: Int64 = -1, l: [(Int, Int)] = []
            enfants(c.corps, c.fin) { x in
                if x.id == 0xB3 { t = Int64(valeur(x)) }
                if x.id == 0xB7 { var n = 0, g = -1; enfants(x.corps, x.fin) { y in if y.id == 0xF7 { n = valeur(y) } else if y.id == 0xF1 { g = valeur(y) }; return true }; l.append((n, g)) }
                return true
            }
            if t >= 0, plausible(t), let g = l.first(where: { v == nil || $0.0 == v }), g.1 >= 0, g.1 < taille - debut { reperes.append((t, debut + g.1)) }
            return true
        }
    }
    /// Un fichier sans index se parcourt une fois en entier.
    func indexer() {
        guard reperes.count < 2, let v = video?.numero else { return }
        var l: [(Int64, Int)] = []
        parcourir(premierGroupe) { b, g in if b.piste == v, b.cle { l.append((b.temps, g)) }; return true }
        reperes = l.map { (temps: $0.0, groupe: $0.1) }.sorted { $0.temps < $1.temps }
    }

    // MARK: images

    /// Rend les blocs dans l'ordre du fichier, à partir d'un groupe, jusqu'à ce que `f` rende faux.
    func parcourir(_ depuis: Int, _ f: (Bloc, Int) -> Bool) {
        var i = depuis, suite = true
        while suite, let g = element(i, taille) {
            guard g.id == 0x1F43B675 else { if g.fin <= i { return }; i = g.fin; continue }
            var t: Int64 = 0, j = g.corps
            while suite, let e = element(j, g.fin) {
                if g.inconnue, e.id == 0x1F43B675 || e.id == 0x1C53BB6B || e.id == 0x1254C367 { break }
                switch e.id {
                case 0xE7: t = Int64(valeur(e))
                case 0xA3: if let b = bloc(e.corps, e.fin, t, nil, nil) { suite = f(b, i) }
                case 0xA0:
                    var c: Element?, cle = true, d: Int64?
                    enfants(e.corps, e.fin) { x in if x.id == 0xA1 { c = x } else if x.id == 0xFB { cle = false } else if x.id == 0x9B { d = Int64(valeur(x)) }; return true }
                    if let c, let b = bloc(c.corps, c.fin, t, cle, d) { suite = f(b, i) }
                default: break
                }
                guard e.fin > j else { return }
                j = e.fin
            }
            i = g.inconnue ? j : g.fin
        }
    }
    private func bloc(_ a: Int, _ b: Int, _ t: Int64, _ cle: Bool?, _ d: Int64?) -> Bloc? {
        guard let (n, l) = nombre(a), a + l + 3 <= b else { return nil }
        let ecart = Int64(Int16(bitPattern: UInt16(entier(a + l, 2)))), marques = octet(a + l + 2)
        var i = a + l + 3, images: [Range<Int>] = []
        let groupage = marques >> 1 & 3
        if groupage == 0 { images = [i..<b] } else {
            // Plusieurs images dans un bloc : leurs tailles sont écrites devant, de trois façons possibles.
            let c = Int(octet(i)) + 1; i += 1
            guard i <= b else { return nil }
            var tailles: [Int] = []
            if groupage == 2 { tailles = Array(repeating: (b - i) / c, count: c) }
            else if groupage == 1 {
                for _ in 0..<(c - 1) { var s = 0; while i < b, octet(i) == 255 { s += 255; i += 1 }; s += Int(octet(i)); i += 1; tailles.append(s) }
            } else if c > 1 {
                guard let (s, l) = nombre(i) else { return nil }
                i += l; tailles = [s]
                for _ in 0..<(c - 2) { guard let (v, l) = nombre(i), let s = tailles.last else { return nil }; i += l; tailles.append(s &+ v &- ((1 << (7 * l - 1)) - 1)) }
            }
            if groupage != 2 { tailles.append(b &- i &- tailles.reduce(0, &+)) }
            for s in tailles { guard s >= 0, i <= b, s <= b - i else { return nil }; images.append(i..<(i + s)); i += s }
        }
        guard plausible(t &+ ecart) else { return nil }
        return Bloc(piste: n, temps: t &+ ecart, cle: cle ?? (marques & 0x80 != 0), images: images, duree: d.flatMap { plausible($0) ? $0 : nil })
    }
}
