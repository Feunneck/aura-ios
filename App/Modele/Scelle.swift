import CommonCrypto
import CryptoKit
import Foundation

/// Fichier fermé par un mot de passe : AES-GCM, avec une clé tirée du mot de passe par PBKDF2-SHA256.
/// Disposition : marque (8), nombre de tours (4), sel (16), puis nonce, contenu chiffré et signature.
enum Scelle {
    private static let marque = Data("AURASAV1".utf8), tours: UInt32 = 600_000

    static func estScelle(_ d: Data) -> Bool { d.starts(with: marque) }
    static func fermer(_ d: Data, _ mot: String) -> Data? {
        let sel = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) })
        let tete = marque + withUnsafeBytes(of: tours.bigEndian) { Data($0) } + sel
        guard let k = cle(mot, sel, tours), let x = try? AES.GCM.seal(d, using: k, authenticating: tete).combined else { return nil }
        return tete + x
    }
    /// nil : mauvais mot de passe, ou fichier abîmé.
    static func ouvrir(_ d: Data, _ mot: String) -> Data? {
        let d = Data(d)
        guard estScelle(d), d.count > 56 else { return nil }
        let n = d[8..<12].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        // Un fichier trafiqué ne doit pas occuper l'iPhone pendant des heures.
        guard (100_000...5_000_000).contains(n), let k = cle(mot, d[12..<28], n), let b = try? AES.GCM.SealedBox(combined: d[28...]) else { return nil }
        return try? AES.GCM.open(b, using: k, authenticating: d[..<28])
    }
    private static func cle(_ mot: String, _ sel: Data, _ tours: UInt32) -> SymmetricKey? {
        // « é » peut s'écrire de deux façons selon le clavier : une seule donne la clé.
        let m = Array(mot.precomposedStringWithCanonicalMapping.utf8).map { CChar(bitPattern: $0) }, s = Array(sel)
        var k = [UInt8](repeating: 0, count: 32)
        let r = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), m, m.count, s, s.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), tours, &k, k.count)
        return r == kCCSuccess ? SymmetricKey(data: k) : nil
    }
}
