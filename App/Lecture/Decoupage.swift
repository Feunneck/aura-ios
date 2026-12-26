import Foundation

/// Présente un MKV téléchargé comme une vidéo HLS : la télé le lit par morceaux de quelques secondes, fabriqués à la demande.
/// Les images ne sont pas retouchées. Seul un son que le Chromecast ne sait pas toujours lire (Dolby) est converti.
final class Decoupage: @unchecked Sendable {
    /// Convertit des paquets de son en AAC stéréo 48 kHz : (piste, paquets avec leur premier échantillon, numéros des images AAC voulues).
    typealias Conversion = @Sendable (Matroska.Piste, [(Data, Int64?)], Range<Int64>) -> [Data]?
    private struct Son { let piste: Matroska.Piste, converti: Bool, nom: String, langue: String, origine: Int64, frequence: Int64 }

    private let mkv: Matroska
    private let video: Matroska.Piste
    private let sons: [Son]
    private let bornes: [(temps: Double, groupe: Int)]
    private let fin: Double
    private let conversion: Conversion
    private let choisi: Int
    /// Faux si la télé ne pourra pas avancer ni reprendre au milieu du film.
    let reprises: Bool
    /// Sous-titres ajoutés par Aura, déjà au format WebVTT.
    var ajout: String?
    private static let horloge = 90_000.0

    /// Son que le Chromecast lit partout, tel quel dans le MKV.
    static func sonCourant(_ c: String) -> Bool { c.hasPrefix("A_AAC") || c.hasPrefix("A_MPEG/L3") || c == "A_OPUS" || c == "A_VORBIS" }
    static func convertible(_ c: String) -> Bool { ["A_AC3", "A_EAC3", "A_DTS", "A_TRUEHD", "A_MPEG/L2", "A_MPEG/L3", "A_FLAC", "A_OPUS", "A_VORBIS"].contains { c.hasPrefix($0) } }

    init?(_ m: Matroska, francais: Bool = true, conversion: @escaping Conversion) {
        guard let v = m.video, v.codec == "V_MPEG4/ISO/AVC" && v.prive.count > 6 || v.codec == "V_MPEGH/ISO/HEVC" && v.prive.count > 22 else { return nil }
        if m.reperes.count < 2 { m.indexer() }
        guard let r0 = m.reperes.first else { return nil }
        // Premier instant de chaque piste de son : il cale la grille des images AAC.
        var premiers: [Int: Int64] = [:]
        let voulus = Set(m.sons.map(\.numero)); var vus = 0
        m.parcourir(r0.groupe) { b, _ in if voulus.contains(b.piste), premiers[b.piste] == nil { premiers[b.piste] = b.temps }; vus += 1; return premiers.count < voulus.count && vus < 4000 }
        var l: [Son] = []
        for p in m.sons {
            guard let t = premiers[p.numero], p.frequence > 0 else { continue }
            let aac = p.codec.hasPrefix("A_AAC"), f = aac ? Int64(p.frequence) : 48_000
            guard aac || Self.convertible(p.codec) else { continue }
            let code = Self.code(p.langue), langue = Locale(identifier: "fr_FR").localizedString(forLanguageCode: code)?.capitalized ?? "Piste \(l.count + 1)"
            l.append(Son(piste: p, converti: !aac, nom: p.nom.isEmpty ? langue : "\(langue) · \(p.nom)", langue: code, origine: Int64((m.secondes(t) * Double(f)).rounded()), frequence: f))
        }
        guard !l.isEmpty || m.sons.isEmpty else { return nil }
        var b: [(Double, Int)] = []
        // Chrome, donc la télé, n'accepte de reprendre une vidéo H.264 que sur une image qui remet tout à zéro (IDR).
        // D'autres images complètes portent la même marque dans le MKV : on les évite, sauf si le film n'a presque que ça.
        var reperes = m.reperes
        if v.codec == "V_MPEG4/ISO/AVC" {
            let n = Int(v.prive[v.prive.startIndex + 4] & 3) + 1, francs = reperes.filter { Self.franche(m, v, $0, n) }
            let instants = francs.map { m.secondes($0.temps) } + [max(m.duree, m.secondes(reperes[reperes.count - 1].temps))]
            let ecart = zip(instants, instants.dropFirst()).map { $1 - $0 }.max() ?? .infinity
            // Un enregistrement coupé n'importe où commence quelques secondes plus loin, sur une image propre.
            let tete = francs.first.map { m.secondes($0.temps) - m.secondes(reperes[0].temps) } ?? .infinity
            reprises = francs.count == reperes.count || ecart < 40 && tete < 15
            if reprises { reperes = francs }
            // Aucune image propre au départ : la télé attendrait sans fin, alors qu'elle peut lire le fichier tel quel.
            else if tete > 0 { return nil }
        } else { reprises = true }
        for r in reperes { let t = m.secondes(r.temps); if b.isEmpty || t - b[b.count - 1].0 >= 6 { b.append((t, r.groupe)) } }
        fin = max(m.duree, b[b.count - 1].0 + 1)
        // Un dernier morceau minuscule se joint au précédent.
        if b.count > 1, fin - b[b.count - 1].0 < 1 { b.removeLast() }
        mkv = m; video = v; sons = l; bornes = b.map { (temps: $0.0, groupe: $0.1) }; self.conversion = conversion
        choisi = l.firstIndex { ($0.langue == "fr") == francais } ?? l.firstIndex { $0.piste.defaut } ?? 0
    }
    private static func franche(_ m: Matroska, _ v: Matroska.Piste, _ r: (temps: Int64, groupe: Int), _ n: Int) -> Bool {
        var idr = false, vus = 0
        m.parcourir(r.groupe) { b, _ in
            vus += 1
            guard b.piste == v.numero, b.temps == r.temps, let z = b.images.first else { return vus < 2000 }
            // Tête de l'image : réglages éventuels, puis la première tranche dit tout.
            let d = v.entete + m.octets(z.lowerBound..<min(z.upperBound, z.lowerBound + 4096)), l = [UInt8](d)
            var i = 0
            while i + n < l.count {
                let t = l[i..<(i + n)].reduce(0) { $0 << 8 | Int($1) }, genre = l[i + n] & 31
                if genre == 5 { idr = true; break }
                if genre == 1 || t <= 0 { break }
                i += n + t
            }
            return false
        }
        return idr
    }
    var sonsCourants: Bool { sons.allSatisfy { Self.sonCourant($0.piste.codec) } }
    var nombre: Int { bornes.count }
    /// Tous les sons à convertir passent-ils ? Vérifié une fois, sur le premier morceau.
    var pret: Bool { sons.allSatisfy { !$0.converti || (morceau($0, 0)?.count ?? 0) > 200 } }

    static func code(_ l: String) -> String {
        let c = l.lowercased().split(separator: "-").first.map(String.init) ?? ""
        return ["fre": "fr", "fra": "fr", "vff": "fr", "eng": "en", "ger": "de", "deu": "de", "spa": "es", "ita": "it", "por": "pt", "jpn": "ja", "ara": "ar", "rus": "ru", "dut": "nl", "nld": "nl", "kor": "ko", "chi": "zh", "zho": "zh", "tur": "tr", "pol": "pl"][c] ?? c
    }

    // MARK: ce que la télé demande

    func reponse(_ nom: String) -> (type: String, corps: Data)? {
        let liste = "application/x-mpegURL", mp4 = "video/mp4"
        if nom == "film.m3u8" { return (liste, Data(maitre().utf8)) }
        if nom == "v.m3u8" { return (liste, Data(playlist("v").utf8)) }
        if nom == "v.mp4" { return (mp4, Boites.debut(video: video)) }
        if nom == "sous.vtt", let ajout { return ("text/vtt", Data(ajout.utf8)) }
        if nom == "sous.m3u8" { return (liste, listeTexte("sous.vtt")) }
        let p = nom.split(whereSeparator: { "-.".contains($0) }).map(String.init)
        guard let tete = p.first, let genre = tete.first, let ext = p.last else { return nil }
        let k = p.count == 3 ? Int(p[1]) : nil
        if genre == "v", ext == "m4s", let k, bornes.indices.contains(k) { return (mp4, images(k)) }
        guard let n = Int(tete.dropFirst()) else { return nil }
        if genre == "a", sons.indices.contains(n) {
            let s = sons[n]
            if ext == "m3u8" { return (liste, Data(playlist("a\(n)").utf8)) }
            if ext == "mp4" { return ("audio/mp4", Boites.debut(son: Self.asc(s.piste, converti: s.converti), frequence: Int(s.frequence), canaux: s.converti ? 2 : s.piste.canaux)) }
            if ext == "m4s", let k, bornes.indices.contains(k) { return morceau(s, k).map { ("audio/mp4", $0) } }
        }
        if genre == "t", mkv.textes.indices.contains(n) {
            if ext == "m3u8" { return (liste, listeTexte("t\(n).vtt")) }
            if ext == "vtt" { return ("text/vtt", Data(soustitres(mkv.textes[n]).utf8)) }
        }
        return nil
    }
    private func listeTexte(_ f: String) -> Data { Data("#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:\(Int(fin) + 1)\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXTINF:\(Self.n(fin)),\n\(f)\n#EXT-X-ENDLIST\n".utf8) }
    private static func n(_ d: Double) -> String { String(format: "%.5f", d) }
    private func maitre() -> String {
        var s = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n"
        func propre(_ t: String) -> String { t.filter { $0 != "\"" && !$0.isNewline } }
        for (i, a) in sons.enumerated() {
            s += "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"son\",NAME=\"\(propre(sons.prefix(i).contains { $0.nom == a.nom } ? "\(a.nom) \(i + 1)" : a.nom))\",\(a.langue.isEmpty ? "" : "LANGUAGE=\"\(propre(a.langue))\",")DEFAULT=\(i == choisi ? "YES" : "NO"),AUTOSELECT=YES,CHANNELS=\"\(a.converti ? 2 : max(1, a.piste.canaux))\",URI=\"a\(i).m3u8\"\n"
        }
        let textes = mkv.textes
        if ajout != nil { s += "#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"texte\",NAME=\"Ajoutés dans Aura\",LANGUAGE=\"fr\",DEFAULT=NO,AUTOSELECT=NO,FORCED=NO,URI=\"sous.m3u8\"\n" }
        for (i, t) in textes.enumerated() {
            let l = Self.code(t.langue), nom = Locale(identifier: "fr_FR").localizedString(forLanguageCode: l)?.capitalized ?? "Sous-titres"
            s += "#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"texte\",NAME=\"\(propre(nom + (t.nom.isEmpty ? "" : " · \(t.nom)"))) \(i + 1)\",LANGUAGE=\"\(propre(l))\",DEFAULT=NO,AUTOSELECT=NO,FORCED=\(t.force ? "YES" : "NO"),URI=\"t\(i).m3u8\"\n"
        }
        let codecs = [Boites.codec(video)] + Set(sons.map { $0.converti ? "mp4a.40.2" : Boites.codecAAC(Self.asc($0.piste, converti: false)) }).sorted()
        let debit = Int(Double(mkv.taille) * 8 / max(1, fin))
        s += "#EXT-X-STREAM-INF:BANDWIDTH=\(debit * 3 / 2),AVERAGE-BANDWIDTH=\(debit),CODECS=\"\(codecs.joined(separator: ","))\"" + (video.largeur > 0 ? ",RESOLUTION=\(video.largeur)x\(video.hauteur)" : "") + (sons.isEmpty ? "" : ",AUDIO=\"son\"") + (textes.isEmpty && ajout == nil ? "" : ",SUBTITLES=\"texte\"") + "\nv.m3u8\n"
        return s
    }
    private func limite(_ k: Int) -> Double { k < bornes.count ? bornes[k].temps : fin }
    private func playlist(_ p: String) -> String {
        let durees = bornes.indices.map { limite($0 + 1) - bornes[$0].temps }
        var s = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:\(Int((durees.max() ?? 6).rounded(.up)))\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI=\"\(p).mp4\"\n"
        for (k, d) in durees.enumerated() { s += "#EXTINF:\(Self.n(d)),\n\(p)-\(k).m4s\n" }
        return s + "#EXT-X-ENDLIST\n"
    }

    // MARK: images

    private func images(_ k: Int) -> Data {
        let a = bornes[k].temps, b = limite(k + 1), dernier = k + 1 == bornes.count, h = Self.horloge
        var l: [(pts: Int64, cle: Bool, zone: Range<Int>)] = [], dedans = false
        mkv.parcourir(bornes[k].groupe) { x, _ in
            guard x.piste == video.numero, let z = x.images.first else { return true }
            let t = mkv.secondes(x.temps)
            if x.cle, !dedans, abs(t - a) < 0.0015 { dedans = true }
            else if x.cle, dedans, !dernier, t > b - 0.0015 { return false }
            if dedans { l.append((Int64((t * h).rounded()), x.cle, z)) }
            return true
        }
        // Le MKV ne dit que l'heure d'affichage ; l'ordre de décodage suit la même suite d'instants.
        let instants = l.map(\.pts).sorted()
        let pas = video.duree > 0 ? Int64((Double(video.duree) * h / 1e9).rounded()) : instants.count > 1 ? (instants[instants.count - 1] - instants[0]) / Int64(instants.count - 1) : 3600
        var e: [Boites.Echantillon] = []; e.reserveCapacity(l.count)
        for (i, x) in l.enumerated() {
            let d = i + 1 < l.count ? instants[i + 1] - instants[i] : max(1, pas)
            e.append(.init(duree: UInt32(clamping: max(0, d)), taille: UInt32(x.zone.count + video.entete.count), cle: x.cle, ecart: Int32(clamping: x.pts - instants[i])))
        }
        return Boites.morceau(k + 1, base: UInt64(max(0, instants.first ?? 0)), e, video: true) { d in for x in l { d.append(self.video.entete); d.append(self.mkv.octets(x.zone)) } }
    }

    // MARK: son

    static func asc(_ p: Matroska.Piste, converti: Bool) -> Data {
        if converti { return Data([0x11, 0x90]) }
        if (2...64).contains(p.prive.count) { return p.prive }
        let f = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000].firstIndex(of: Int(p.frequence)) ?? 3
        let v = UInt16(2 << 11 | f << 7 | min(7, p.canaux) << 3)
        return Data([UInt8(v >> 8), UInt8(v & 255)])
    }
    private func morceau(_ s: Son, _ k: Int) -> Data? {
        let f = Double(s.frequence)
        // Les images de son tombent sur une grille fixe, la même pour tous les morceaux : aucun trou d'un morceau à l'autre.
        func rang(_ t: Double) -> Int64 { max(0, Int64(((t * f - Double(s.origine)) / 1024).rounded(.up))) }
        let n0 = k == 0 ? 0 : rang(bornes[k].temps), n1 = max(n0, rang(limite(k + 1)))
        let paquet: Double = s.converti ? (!s.piste.codec.hasPrefix("A_MPEG") ? 1536 : s.piste.frequence < 32_000 ? 576 : 1152) / s.piste.frequence : 1024 / f
        let marge = s.converti ? 0.2 : 0.05
        let t0 = (Double(s.origine) + Double(n0) * 1024) / f - marge, t1 = (Double(s.origine) + Double(n1) * 1024) / f + marge
        // L'heure n'est sûre que pour la première image d'un bloc ; les autres la suivent (nil).
        var l: [(Double?, Range<Int>)] = []
        mkv.parcourir(bornes[max(0, k - 1)].groupe) { x, _ in
            let t = mkv.secondes(x.temps)
            // Le son et l'image sont entrelacés à peu près : on lit un peu au-delà.
            if t > t1 + 3 { return false }
            if x.piste == s.piste.numero, s.converti { if t >= t0 - 0.2, t <= t1 { for (i, z) in x.images.enumerated() { l.append((i == 0 ? t : nil, z)) } } }
            else if x.piste == s.piste.numero { for (i, z) in x.images.enumerated() { let u = t + Double(i) * paquet; if u >= t0 - paquet, u <= t1 { l.append((u, z)) } } }
            return true
        }
        let tete = s.piste.entete
        func donnees(_ z: Range<Int>) -> Data { tete.isEmpty ? mkv.octets(z) : tete + mkv.octets(z) }
        var e: [Data] = [], debut = n0
        if s.converti {
            guard !l.isEmpty else { return Boites.morceau(k + 1, base: UInt64(max(0, s.origine + n0 * 1024)), [], video: false) { _ in } }
            guard let r = conversion(s.piste, l.map { p in (donnees(p.1), p.0.map { Int64(($0 * f).rounded()) - s.origine }) }, n0..<n1) else {
                // Un passage abîmé reste muet ; seul le tout premier morceau décide si ce son est lisible.
                return k == 0 ? nil : Boites.morceau(k + 1, base: UInt64(max(0, s.origine + n0 * 1024)), [], video: false) { _ in }
            }
            e = r
        } else {
            var suivant = n0, premier = true
            for case let (u?, z) in l {
                let n = Int64(((u * f - Double(s.origine)) / 1024).rounded())
                guard n >= n0, n < n1 else { continue }
                if premier { debut = n; suivant = n; premier = false }
                // Les heures du MKV sont arrondies à la milliseconde : les images se suivent, sauf vrai trou.
                if n > suivant + 1 { while suivant < n, let d = e.last { e.append(d); suivant += 1 } }
                e.append(donnees(z)); suivant += 1
            }
        }
        return Boites.morceau(k + 1, base: UInt64(max(0, s.origine + debut * 1024)), e.map { .init(duree: 1024, taille: UInt32($0.count), cle: true, ecart: 0) }, video: false) { d in for x in e { d.append(x) } }
    }

    // MARK: sous-titres

    /// Tout le fichier est à parcourir : une fois par langue suffit. La file de l'atelier est seule à y toucher.
    private var gardes: [Int: String] = [:]
    private func soustitres(_ p: Matroska.Piste) -> String {
        if let g = gardes[p.numero] { return g }
        var s = "WEBVTT\nX-TIMESTAMP-MAP=LOCAL:00:00:00.000,MPEGTS:0\n\n"
        func heure(_ t: Double) -> String { let m = Int((max(0, t) * 1000).rounded()); return String(format: "%02d:%02d:%02d.%03d", m / 3_600_000, m / 60_000 % 60, m / 1000 % 60, m % 1000) }
        let ass = p.codec.hasPrefix("S_TEXT/ASS") || p.codec.hasPrefix("S_TEXT/SSA")
        mkv.parcourir(bornes[0].groupe) { b, _ in
            guard b.piste == p.numero, let z = b.images.first else { return true }
            var t = String(decoding: p.entete + mkv.octets(z), as: UTF8.self)
            if ass { t = t.split(separator: ",", maxSplits: 8, omittingEmptySubsequences: false).last.map(String.init) ?? ""; t = t.replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression) }
            t = t.replacingOccurrences(of: "</?font[^>]*>", with: "", options: .regularExpression).replacingOccurrences(of: "-->", with: "→").split(whereSeparator: \.isNewline).joined(separator: "\n")
            let a = mkv.secondes(b.temps), d = b.duree.map(mkv.secondes) ?? 3
            if !t.isEmpty { s += "\(heure(a)) --> \(heure(a + d))\n\(t)\n\n" }
            return true
        }
        gardes[p.numero] = s
        return s
    }
}

/// Les boîtes d'un fichier MP4 en morceaux.
enum Boites {
    struct Echantillon { let duree: UInt32, taille: UInt32, cle: Bool, ecart: Int32 }
    private static func u16(_ v: Int) -> Data { Data([UInt8(v >> 8 & 255), UInt8(v & 255)]) }
    private static func u32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
    private static func u64(_ v: UInt64) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
    private static func b(_ n: String, _ l: Data...) -> Data { let c = l.reduce(Data(), +); return u32(UInt32(c.count + 8)) + Data(n.utf8) + c }
    private static func plein(_ version: UInt32, _ marques: UInt32) -> Data { u32(version << 24 | marques) }
    private static let matrice = u32(0x10000) + Data(count: 12) + u32(0x10000) + Data(count: 12) + u32(0x4000_0000)

    static func debut(video p: Matroska.Piste) -> Data {
        let avc = p.codec == "V_MPEG4/ISO/AVC"
        let entree = b(avc ? "avc1" : "hvc1", Data(count: 6), u16(1), Data(count: 16), u16(p.largeur), u16(p.hauteur), u32(0x480000), u32(0x480000), u32(0), u16(1), Data(count: 32), u16(24), u16(0xFFFF), b(avc ? "avcC" : "hvcC", p.prive))
        return debut(90_000, "vide", "Video", b("vmhd", plein(0, 1), Data(count: 8)), entree, largeur: p.largeur, hauteur: p.hauteur)
    }
    static func debut(son asc: Data, frequence: Int, canaux: Int) -> Data {
        func desc(_ t: UInt8, _ d: Data) -> Data { Data([t, UInt8(d.count)]) + d }
        let es = desc(3, u16(1) + Data([0]) + desc(4, Data([0x40, 0x15, 0, 0, 0]) + u32(256_000) + u32(192_000) + desc(5, asc)) + desc(6, Data([2])))
        let entree = b("mp4a", Data(count: 6), u16(1), Data(count: 8), u16(canaux), u16(16), u32(0), u32(UInt32(min(frequence, 65_535)) << 16), b("esds", plein(0, 0), es))
        return debut(UInt32(frequence), "soun", "Son", b("smhd", plein(0, 0), Data(count: 4)), entree, largeur: 0, hauteur: 0)
    }
    private static func debut(_ horloge: UInt32, _ genre: String, _ nom: String, _ tete: Data, _ entree: Data, largeur: Int, hauteur: Int) -> Data {
        let stbl = b("stbl", b("stsd", plein(0, 0), u32(1), entree), b("stts", plein(0, 0), u32(0)), b("stsc", plein(0, 0), u32(0)), b("stsz", plein(0, 0), u32(0), u32(0)), b("stco", plein(0, 0), u32(0)))
        let minf = b("minf", tete, b("dinf", b("dref", plein(0, 0), u32(1), b("url ", plein(0, 1)))), stbl)
        let mdia = b("mdia", b("mdhd", plein(0, 0), Data(count: 8), u32(horloge), u32(0), u16(0x55C4), u16(0)), b("hdlr", plein(0, 0), u32(0), Data(genre.utf8), Data(count: 12), Data(nom.utf8), Data([0])), minf)
        let tkhd = b("tkhd", plein(0, 7), Data(count: 8), u32(1), u32(0), u32(0), Data(count: 8), u16(0), u16(0), u16(genre == "soun" ? 0x100 : 0), u16(0), matrice, u32(UInt32(largeur) << 16), u32(UInt32(hauteur) << 16))
        let mvhd = b("mvhd", plein(0, 0), Data(count: 8), u32(1000), u32(0), u32(0x10000), u16(0x100), Data(count: 10), matrice, Data(count: 24), u32(2))
        let ftyp = b("ftyp", Data("iso6".utf8), u32(1), Data("iso6cmfcmp41".utf8))
        return ftyp + b("moov", mvhd, b("trak", tkhd, mdia), b("mvex", b("trex", plein(0, 0), u32(1), u32(1), u32(0), u32(0), u32(0))))
    }
    static func morceau(_ n: Int, base: UInt64, _ l: [Echantillon], video: Bool, _ remplir: (inout Data) -> Void) -> Data {
        let octets = l.reduce(0) { $0 + Int($1.taille) }
        // Durée, taille, marques et décalage signé pour chaque image.
        var t = Data(); t.reserveCapacity(l.count * 16)
        for e in l { t.append(u32(e.duree)); t.append(u32(e.taille)); t.append(u32(e.cle ? 0x0200_0000 : 0x0101_0000)); t.append(withUnsafeBytes(of: e.ecart.bigEndian) { Data($0) }) }
        func moof(_ place: UInt32) -> Data {
            b("moof", b("mfhd", plein(0, 0), u32(UInt32(n))), b("traf", b("tfhd", plein(0, 0x020000), u32(1)), b("tfdt", plein(1, 0), u64(base)), b("trun", plein(1, 0xF01), u32(UInt32(l.count)), u32(place), t)))
        }
        var d = b("styp", Data("msdh".utf8), u32(0), Data("msdhcmfc".utf8))
        d.append(moof(UInt32(moof(0).count + 8)))
        d.reserveCapacity(d.count + octets + 8)
        d.append(u32(UInt32(octets + 8))); d.append(Data("mdat".utf8))
        remplir(&d)
        return d
    }

    // MARK: noms des formats

    static func codec(_ p: Matroska.Piste) -> String {
        let c = [UInt8](p.prive)
        if p.codec == "V_MPEG4/ISO/AVC" { return "avc1." + c[1...3].map { String(format: "%02X", $0) }.joined() }
        // Profil, compatibilités (bits retournés), niveau, contraintes sans les zéros de la fin.
        var compat: UInt32 = 0
        for i in 0..<4 { compat = compat << 8 | UInt32(c[2 + i]) }
        var inverse: UInt32 = 0
        for i in 0..<32 where compat >> UInt32(i) & 1 == 1 { inverse |= 1 << UInt32(31 - i) }
        var contraintes = Array(c[6...11]); while contraintes.last == 0 { contraintes.removeLast() }
        return "hvc1." + ["", "A", "B", "C"][Int(c[1] >> 6)] + "\(c[1] & 31)." + String(inverse, radix: 16, uppercase: true) + "." + (c[1] & 32 != 0 ? "H" : "L") + "\(c[12])" + contraintes.map { "." + String($0, radix: 16, uppercase: true) }.joined()
    }
    static func codecAAC(_ asc: Data) -> String { "mp4a.40.\(max(1, (asc.first ?? 0x10) >> 3))" }
}
