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
    @State private var fichier: Data?
    @State private var demande = false
    @State private var faux = false
    @State private var mot = ""
    @State private var panne: String?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $ouvert, allowedContentTypes: [.propertyList, .data]) { r in
                guard case .success(let u) = r else { return }
                let d = Magasin.lireFichier(u)
                Task {
                    // Le sélecteur de fichiers finit de se fermer, sinon le message suivant ne s'affiche pas.
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let d else { magasin.avis = "Ce fichier n'a pas pu être lu."; return }
                    if Scelle.estScelle(d) { fichier = d; mot = ""; faux = false; demande = true; return }
                    let ok = await magasin.importer(d)
                    magasin.avis = !ok ? "Ce fichier n'est pas une sauvegarde d'Aura." : magasin.connecte ? "Sauvegarde restaurée." : "Sauvegarde restaurée. Connecte-toi pour retrouver tes favoris."
                }
            }
            .alert(faux ? "Mot de passe incorrect" : "Mot de passe de la sauvegarde", isPresented: $demande) {
                SecureField("Mot de passe", text: $mot)
                Button("Restaurer") { restaurer() }
                Button("Annuler", role: .cancel) { mot = ""; fichier = nil }
            } message: { if faux { Text("Essaie encore, ou choisis un autre fichier.") } }
            .alert("Le serveur n'accepte pas ce compte", isPresented: Binding(get: { panne != nil }, set: { if !$0 { panne = nil } }), presenting: panne) { _ in
                Button("Restaurer sans le compte") { restaurer(sansCompte: true) }
                Button("Annuler", role: .cancel) { mot = ""; fichier = nil }
            } message: { Text("\($0)\nTes favoris, tes reprises, tes clés et tes réglages peuvent revenir quand même.") }
    }
    private func restaurer(sansCompte: Bool = false) {
        guard let d = fichier else { return }
        let m = mot
        Task {
            let b = await magasin.restaurerPuisDire(d, m, sansCompte: sansCompte)
            switch b {
            case .motFaux: mot = ""; faux = true; demande = true
            case .serveur(let e): panne = e
            case .bon, .illisible: mot = ""; fichier = nil
            }
        }
    }
}
