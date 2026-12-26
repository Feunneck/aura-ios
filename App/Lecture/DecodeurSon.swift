import Foundation

/// Décode quelques secondes de son d'un film en stéréo 48 kHz.
enum DecodeurSon {
    /// `instants` : premier échantillon de chaque paquet, à 48 kHz. Rend l'instant du premier échantillon obtenu et les échantillons, gauche et droite alternés.
    static func stereo(_ p: Matroska.Piste, _ paquets: [(Data, Int64?)]) -> (debut: Int64, sons: [Float])? {
        let s = p.prive.withUnsafeBytes { aura_son_ouvrir(p.codec, Int32(p.frequence), Int32(p.canaux), $0.bindMemory(to: UInt8.self).baseAddress, Int32($0.count)) }
        guard let s else { return nil }
        defer { aura_son_fermer(s) }
        var debut: Int64?, l: [Float] = []
        l.reserveCapacity(48_000 * 2 * 12)
        for (d, t) in paquets {
            var sortie: UnsafePointer<Float>?
            let n = Int(d.withUnsafeBytes { aura_son_decoder(s, $0.bindMemory(to: UInt8.self).baseAddress, Int32($0.count), &sortie) })
            guard n > 0, let sortie else { continue }
            if let debut, let t {
                // Les heures du MKV sont arrondies : seul un vrai trou est comblé par du silence.
                let ecart = Int(clamping: t - debut) - l.count / 2
                if ecart > 1500, ecart < 48_000 * 60 { l.append(contentsOf: repeatElement(0, count: ecart * 2)) }
            } else if debut == nil { debut = t ?? 0 }
            l.append(contentsOf: UnsafeBufferPointer(start: sortie, count: n * 2))
        }
        return debut.map { ($0, l) }
    }
}
