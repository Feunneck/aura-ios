import SwiftUI

struct ConnexionView: View {
    @Environment(Magasin.self) private var magasin
    @State private var serveur = ""
    @State private var utilisateur = ""
    @State private var motDePasse = ""
    @State private var enCours = false
    @State private var restaurer = false
    @State private var erreur: String?
    @FocusState private var champ: Int?

    private var compte: Compte? { Compte(saisie: serveur, utilisateur: utilisateur, motDePasse: motDePasse) }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                LogoAura(taille: 92).padding(.top, 48)
                VStack(spacing: 6) {
                    Text("Aura").font(.system(size: 40, weight: .heavy, design: .rounded))
                    Text("Connecte ton abonnement Xtream").foregroundStyle(.secondary)
                }
                VStack(spacing: 12) {
                    ligne("Serveur, par exemple http://serveur:8080", texte: $serveur, n: 0).keyboardType(.URL).textContentType(.URL)
                    ligne("Nom d'utilisateur", texte: $utilisateur, n: 1).textContentType(.username)
                    SecureField("Mot de passe", text: $motDePasse).textContentType(.password).focused($champ, equals: 2).submitLabel(.go)
                        .onSubmit(connecter).modifier(Cadre())
                }
                if let erreur { Label(erreur, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading) }
                Button(action: connecter) {
                    Group { if enCours { ProgressView().tint(.white) } else { Text("Se connecter").fontWeight(.bold) } }
                        .frame(maxWidth: .infinity, minHeight: 52).background(LinearGradient.bouton, in: Capsule()).foregroundStyle(.white)
                }
                .disabled(compte == nil || enCours).opacity(compte == nil ? 0.45 : 1).accessibilityIdentifier("connexion")
                Button { restaurer = true } label: { Label("Restaurer une sauvegarde", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity, minHeight: 48).surface(24) }.disabled(enCours).accessibilityIdentifier("restaurer")
                Button("Découvrir avec des contenus de démonstration") { Task { await magasin.ouvrirDemo() } }.font(.callout).frame(minHeight: 44)
                if let compte, compte.serveur.scheme != "https" {
                    Label("Adresse en http : tes identifiants circulent en clair sur le réseau. Si ton fournisseur propose une adresse https, préfère-la.", systemImage: "lock.open")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text("Tu peux aussi coller ton lien M3U complet dans le champ Serveur. Tes identifiants restent dans le trousseau de cet iPhone et ne sont envoyés qu'à ton serveur.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24).padding(.bottom, 32).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .restauration($restaurer).scrollDismissesKeyboard(.interactively).background { FondAura() }
    }

    private func ligne(_ titre: String, texte: Binding<String>, n: Int) -> some View {
        TextField(titre, text: texte).textInputAutocapitalization(.never).autocorrectionDisabled()
            .focused($champ, equals: n).submitLabel(.next).onSubmit { champ = n + 1 }.modifier(Cadre())
    }
    private func connecter() {
        guard let compte, !enCours else { return }
        champ = nil; enCours = true; erreur = nil
        Task {
            do { try await magasin.connecter(compte) } catch { erreur = error.localizedDescription }
            enCours = false
        }
    }
}

private struct Cadre: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 16).frame(minHeight: 52).surface(14)
    }
}
