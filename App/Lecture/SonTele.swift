import AVFoundation

/// Convertit un son que les télés lisent mal (Dolby, DTS…) en AAC stéréo, lisible partout.
enum SonTele {
    static let conversion: Decoupage.Conversion = { piste, paquets, rangs in
        guard !rangs.isEmpty else { return [] }
        guard let (premier, sons) = DecodeurSon.stereo(piste, paquets), !sons.isEmpty else { return nil }
        guard let stereo = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2) else { return nil }
        var a = AudioStreamBasicDescription(); a.mFormatID = kAudioFormatMPEG4AAC; a.mSampleRate = 48_000; a.mChannelsPerFrame = 2; a.mFramesPerPacket = 1024
        guard let aac = AVAudioFormat(streamDescription: &a), let enco = AVAudioConverter(from: stereo, to: aac) else { return nil }
        enco.bitRate = 192_000
        // Tous les morceaux partagent la même grille : quelques images d'élan, jetées ensuite, évitent le clic à la jonction.
        let elan = 5, voulus = rangs.count, n = sons.count / 2, amorce = Int64(enco.primeInfo.leadingFrames > 0 ? enco.primeInfo.leadingFrames : 2112)
        let longueur = (voulus + elan + 4) * 1024, debut = Int(clamping: rangs.lowerBound * 1024 - Int64(elan * 1024) + amorce - premier)
        guard let mix = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: AVAudioFrameCount(longueur)), let m = mix.floatChannelData else { return nil }
        mix.frameLength = AVAudioFrameCount(longueur)
        sons.withUnsafeBufferPointer { s in
            for i in 0..<longueur {
                let j = debut + i
                guard j >= 0, j < n else { m[0][i] = 0; m[1][i] = 0; continue }
                m[0][i] = max(-1, min(1, s[2 * j])); m[1][i] = max(-1, min(1, s[2 * j + 1]))
            }
        }
        let place = AVAudioCompressedBuffer(format: aac, packetCapacity: AVAudioPacketCount(voulus + elan + 8), maximumPacketSize: max(1536, enco.maximumOutputPacketSize))
        var servi = false, erreur: NSError?
        let f = enco.convert(to: place, error: &erreur) { _, etat in
            if servi { etat.pointee = .endOfStream; return nil }
            servi = true; etat.pointee = .haveData; return mix
        }
        guard f != .error, Int(place.packetCount) >= elan + voulus, let z = place.packetDescriptions else { return nil }
        return (elan..<(elan + voulus)).map { Data(bytes: place.data.advanced(by: Int(z[$0].mStartOffset)), count: Int(z[$0].mDataByteSize)) }
    }
}
