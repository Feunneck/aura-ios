import Foundation
import Security

/// Identifiants rangés dans le trousseau de l'iPhone, jamais dans un fichier.
enum Coffre {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "io.aura.lecteur", kSecAttrAccount as String: "compte"]

    @discardableResult static func ranger(_ compte: Compte) -> Bool {
        guard let d = try? JSONEncoder().encode(compte) else { return false }
        SecItemDelete(base as CFDictionary)
        var q = base
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    static func lire() -> Compte? {
        var q = base
        q[kSecReturnData as String] = true
        var r: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return nil }
        return try? JSONDecoder().decode(Compte.self, from: d)
    }
    static func vider() { SecItemDelete(base as CFDictionary) }

    /// Clé personnelle d'un service (TMDB), rangée au même endroit.
    private static func requete(_ nom: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "io.aura.lecteur.cles", kSecAttrAccount as String: nom] }
    static func secret(_ nom: String) -> String? {
        var q = requete(nom), r: CFTypeRef?
        q[kSecReturnData as String] = true
        return SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess ? (r as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil
    }
    static func secret(_ nom: String, _ valeur: String?) {
        SecItemDelete(requete(nom) as CFDictionary)
        guard let valeur, !valeur.isEmpty else { return }
        var q = requete(nom)
        q[kSecValueData as String] = Data(valeur.utf8); q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
