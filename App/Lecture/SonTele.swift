import AVFoundation

/// Convertit le son Dolby ou MP3 d'un MKV en AAC stéréo, que toutes les télés savent lire.
enum SonTele {
    /// Disposition réellement codée, lue dans le son : l'en-tête du MKV se trompe parfois. `mode` est celui du Dolby, 2 pour la stéréo.
    static func disposition(_ d: Data, _ annonces: Int) -> (canaux: Int, mode: Int, graves: Bool) {
        let b = [UInt8](d.prefix(8))
        guard b.count == 8, b[0] == 0x0B, b[1] == 0x77 else { return annonces > 1 ? (2, 2, false) : (1, 1, false) }
        let table = [2, 1, 2, 3, 3, 4, 4, 5]
        if b[5] >> 3 > 10 { let m = Int(b[4] >> 1 & 7), g = b[4] & 1 == 1; return (table[m] + (g ? 1 : 0), m, g) }
        let m = Int(b[6] >> 5)
        // Le bit du caisson de basses se déplace selon les réglages écrits avant lui.
        let saute = (m & 1 == 1 && m != 1 ? 2 : 0) + (m & 4 != 0 ? 2 : 0) + (m == 2 ? 2 : 0), g = b[6] >> UInt8(4 - saute) & 1 == 1
        return (table[m] + (g ? 1 : 0), m, g)
    }
    /// Gauche et droite toujours en tête : le mélange stéréo a besoin de savoir qui est qui.
    private static func plan(_ mode: Int, _ graves: Bool) -> AudioChannelLayoutTag? {
        switch (mode, graves) {
        case (1, _), (0, false), (2, false): nil
        case (0, true), (2, true): kAudioChannelLayoutTag_DVD_4
        case (3, false): kAudioChannelLayoutTag_MPEG_3_0_A
        case (3, true): kAudioChannelLayoutTag_DVD_10
        case (4, false): kAudioChannelLayoutTag_ITU_2_1
        case (4, true): kAudioChannelLayoutTag_DVD_5
        case (5, false): kAudioChannelLayoutTag_MPEG_4_0_A
        case (5, true): kAudioChannelLayoutTag_DVD_11
        case (6, false): kAudioChannelLayoutTag_ITU_2_2
        case (6, true): kAudioChannelLayoutTag_DVD_6
        case (7, false): kAudioChannelLayoutTag_MPEG_5_0_A
        default: kAudioChannelLayoutTag_MPEG_5_1_A
        }
    }
    static let conversion: Decoupage.Conversion = { piste, paquets, premier, rangs in
        guard let tete = paquets.first, !rangs.isEmpty else { return rangs.isEmpty ? [] : nil }
        let mp3 = piste.codec.hasPrefix("A_MPEG"), (nb, mode, graves) = disposition(tete, piste.canaux), parPaquet: UInt32 = !mp3 ? 1536 : piste.frequence < 32_000 ? 576 : 1152
        var d = AudioStreamBasicDescription()
        d.mFormatID = mp3 ? kAudioFormatMPEGLayer3 : piste.codec == "A_EAC3" ? kAudioFormatEnhancedAC3 : kAudioFormatAC3
        d.mSampleRate = piste.frequence; d.mFramesPerPacket = parPaquet; d.mChannelsPerFrame = UInt32(nb)
        let sortie = plan(mode, graves).flatMap { AVAudioChannelLayout(layoutTag: $0) }.map { AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: $0) } ?? AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: UInt32(nb))
        guard let entree = AVAudioFormat(streamDescription: &d), let sortie, let deco = AVAudioConverter(from: entree, to: sortie) else { return nil }

        // Décodage
        let total = paquets.reduce(0) { $0 + $1.count }, large = paquets.map(\.count).max() ?? 1
        let source = AVAudioCompressedBuffer(format: entree, packetCapacity: AVAudioPacketCount(paquets.count), maximumPacketSize: large)
        guard total <= Int(source.byteCapacity), let descriptions = source.packetDescriptions else { return nil }
        var place = 0
        for (i, p) in paquets.enumerated() {
            p.copyBytes(to: source.data.advanced(by: place).assumingMemoryBound(to: UInt8.self), count: p.count)
            descriptions[i] = AudioStreamPacketDescription(mStartOffset: Int64(place), mVariableFramesInPacket: 0, mDataByteSize: UInt32(p.count)); place += p.count
        }
        source.packetCount = AVAudioPacketCount(paquets.count); source.byteLength = UInt32(place)
        let capacite = AVAudioFrameCount(Double(paquets.count) * Double(d.mFramesPerPacket) * 48_000 / piste.frequence) + 8192
        guard let pcm = AVAudioPCMBuffer(pcmFormat: sortie, frameCapacity: capacite) else { return nil }
        var donne = false, erreur: NSError?
        let e = deco.convert(to: pcm, error: &erreur) { _, etat in
            if donne { etat.pointee = .endOfStream; return nil }
            donne = true; etat.pointee = .haveData; return source
        }
        guard e != .error, pcm.frameLength > 0, let voies = pcm.floatChannelData else { return nil }
        let n = Int(pcm.frameLength)

        // Mélange stéréo et encodage, calés sur la grille commune à tous les morceaux.
        guard let stereo = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2) else { return nil }
        var a = AudioStreamBasicDescription(); a.mFormatID = kAudioFormatMPEG4AAC; a.mSampleRate = 48_000; a.mChannelsPerFrame = 2; a.mFramesPerPacket = 1024
        guard let aac = AVAudioFormat(streamDescription: &a), let enco = AVAudioConverter(from: stereo, to: aac) else { return nil }
        enco.bitRate = 192_000
        let elan = 5, voulus = rangs.count, amorce = Int64(enco.primeInfo.leadingFrames > 0 ? enco.primeInfo.leadingFrames : 2112)
        let longueur = (voulus + elan + 4) * 1024, debut = Int(rangs.lowerBound * 1024 - Int64(elan * 1024) + amorce - premier)
        guard let mix = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: AVAudioFrameCount(longueur)), let m = mix.floatChannelData else { return nil }
        mix.frameLength = AVAudioFrameCount(longueur)
        for i in 0..<longueur {
            let j = debut + i
            guard j >= 0, j < n else { m[0][i] = 0; m[1][i] = 0; continue }
            var g = voies[0][j], r = nb > 1 ? voies[1][j] : g
            if mode == 7, graves { let c = voies[2][j] * 0.707; g = (g + c + voies[4][j] * 0.6) * 0.7; r = (r + c + voies[5][j] * 0.6) * 0.7 }
            else if mode == 7 { let c = voies[2][j] * 0.707; g = (g + c + voies[3][j] * 0.6) * 0.7; r = (r + c + voies[4][j] * 0.6) * 0.7 }
            else if nb > 2 { var x: Float = 0; for k in 2..<nb { x += voies[k][j] }; g = (g + x * 0.6) * 0.7; r = (r + x * 0.6) * 0.7 }
            m[0][i] = max(-1, min(1, g)); m[1][i] = max(-1, min(1, r))
        }
        let place2 = AVAudioCompressedBuffer(format: aac, packetCapacity: AVAudioPacketCount(voulus + elan + 8), maximumPacketSize: max(1536, enco.maximumOutputPacketSize))
        var servi = false
        let f = enco.convert(to: place2, error: &erreur) { _, etat in
            if servi { etat.pointee = .endOfStream; return nil }
            servi = true; etat.pointee = .haveData; return mix
        }
        guard f != .error, Int(place2.packetCount) >= elan + voulus, let z = place2.packetDescriptions else { return nil }
        return (elan..<(elan + voulus)).map { Data(bytes: place2.data.advanced(by: Int(z[$0].mStartOffset)), count: Int(z[$0].mDataByteSize)) }
    }
}
