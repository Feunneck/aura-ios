import SwiftUI
import UniformTypeIdentifiers

/// Crée le fichier complet : tout ce qu'il faut pour retrouver Aura sur un iPhone neuf.
struct SauvegardeView: View {
    @Environment(Magasin.self) private var magasin
    @Environment(\.dismiss) private var fermer
    @State private var mot = ""
    @State private var encore = ""
    @State private var travail = false
    @State private var fichier: URL?
    @State private var rate = false
    private var pret: Bool { mot.count >= 8 && mot == encore }

    var body: some View {
        NavigationStack {
            Form {
                if let fichier {
                    Section {
                        ShareLink(item: fichier) { Label("Enregistrer le fichier", systemImage: "square.and.arrow.up").fontWeight(.semibold) }.accessibilityIdentifier("partager-sauvegarde")
                    } footer: { Text("Choisis « Enregistrer dans Fichiers », puis iCloud Drive : le fichier reste disponible même si tu supprimes Aura.") }.listRowBackground(Color.carte)
                } else {
                    Section {
                        SecureField("Mot de passe", text: $mot).accessibilityIdentifier("mot-1")
                        SecureField("Le même, encore une fois", text: $encore).accessibilityIdentifier("mot-2")
                    } footer: {
                        if !mot.isEmpty, mot.count < 8 { Text("8 caractères au minimum.").foregroundStyle(.orange) }
                        else if !encore.isEmpty, mot != encore { Text("Les deux mots de passe sont différents.").foregroundStyle(.orange) }
                        else { Text("Le fichier contient ton serveur, tes identifiants, tes clés, tes favoris, tes reprises et tes réglages, chiffrés avec ce mot de passe. Si tu l'oublies, personne ne pourra rouvrir le fichier.") }
                    }.textInputAutocapitalization(.never).autocorrectionDisabled().listRowBackground(Color.carte)
                    Section {
                        Button {
                            travail = true; rate = false
                            Task { fichier = await magasin.exporterComplet(mot); rate = fichier == nil; travail = false }
                        } label: { HStack { Text("Créer la sauvegarde").fontWeight(.semibold); if travail { Spacer(); ProgressView() } } }.disabled(!pret || travail).accessibilityIdentifier("creer-sauvegarde")
                        if rate { Text("Le fichier n'a pas pu être créé.").font(.footnote).foregroundStyle(.orange) }
                    }.listRowBackground(Color.carte)
                }
            }
            .scrollContentBackground(.hidden).background { FondAura() }
            .navigationTitle("Sauvegarde complète").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { fermer() } } }
            .interactiveDismissDisabled(travail)
        }
    }
}

extension View {
    /// Choix du fichier, mot de passe s'il en faut un, puis résultat : le même parcours dans les réglages et à la connexion.
    func restauration(_ ouvert: Binding<Bool>) -> some View { modifier(Restauration(ouvert: ouvert)) }
}
private struct Restauration: ViewModifier {
    @Binding var ouvert: Bool
    @Environment(Magasin.self) private var magasin
    @State private var scelle: Data?
    @State private var mot = ""
    @State private var travail = false
    @State private var retour: String?

    func body(content: Content) -> some View {
        content
            .overlay { if travail { ProgressView("Restauration…").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)) } }
            .disabled(travail)
            .fileImporter(isPresented: $ouvert, allowedContentTypes: [.propertyList, .data]) { r in
                guard case .success(let u) = r else { return }
                guard let d = Magasin.lireFichier(u) else { retour = "Ce fichier n'a pas pu être lu."; return }
                if Scelle.estScelle(d) { mot = ""; Task { try? await Task.sleep(for: .milliseconds(400)); scelle = d } }
                else { retour = magasin.importer(d) ? (magasin.connecte ? "Sauvegarde restaurée." : "Sauvegarde restaurée. Connecte-toi pour retrouver tes favoris.") : "Ce fichier n'est pas une sauvegarde d'Aura." }
            }
            .alert("Mot de passe de la sauvegarde", isPresented: Binding(get: { scelle != nil }, set: { if !$0 { scelle = nil } }), presenting: scelle) { d in
                SecureField("Mot de passe", text: $mot)
                Button("Restaurer") { restaurer(d) }
                Button("Annuler", role: .cancel) {}
            }
            .alert(retour ?? "", isPresented: Binding(get: { retour != nil }, set: { if !$0 { retour = nil } })) { Button("OK") {} }
    }
    private func restaurer(_ d: Data) {
        let m = mot; mot = ""; travail = true
        Task {
            let r = await magasin.restaurer(d, m)
            travail = false; retour = r ?? "Tout est restauré."
        }
    }
}
