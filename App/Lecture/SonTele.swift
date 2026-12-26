import Foundation

/// Convertit un son que les télés lisent mal (Dolby, DTS…) en AAC stéréo, lisible partout.
/// Tout se fait dans l'appli : les codecs d'iOS passent par un service partagé, qui peut manquer iPhone verrouillé.
enum SonTele {
    static let conversion: Decoupage.Conversion = { piste, paquets, rangs in
        guard !rangs.isEmpty else { return [] }
        guard rangs.count < 20_000, let (premier, sons) = DecodeurSon.stereo(piste, paquets), !sons.isEmpty else { return nil }
        // Tous les morceaux partagent la même grille : quelques images d'élan, jetées ensuite, évitent le clic à la jonction.
        let elan = 4, images = rangs.count + elan + 1, n = sons.count / 2
        let debut = Int(clamping: (rangs.lowerBound - Int64(elan) + 1) * 1024 - premier)
        var mix = [Float](repeating: 0, count: images * 2048)
        for i in max(0, -debut)..<max(max(0, -debut), min(images * 1024, n - debut)) {
            let j = 2 * (debut + i)
            mix[2 * i] = max(-1, min(1, sons[j])); mix[2 * i + 1] = max(-1, min(1, sons[j + 1]))
        }
        var octets = [UInt8](repeating: 0, count: images * 1536), tailles = [Int32](repeating: 0, count: images)
        let faites = Int(aura_aac_encoder(mix, Int32(images), &octets, Int32(octets.count), &tailles))
        guard faites >= elan + rangs.count else { return nil }
        var place = 0, l: [Data] = []; l.reserveCapacity(rangs.count)
        for i in 0..<(elan + rangs.count) { let t = Int(tailles[i]); if i >= elan { l.append(Data(octets[place..<(place + t)])) }; place += t }
        return l
    }
}
