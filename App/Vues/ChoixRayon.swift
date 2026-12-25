import SwiftUI

/// Toutes les catégories dans une liste où l'on peut chercher : plus rapide que cent pastilles à faire défiler.
struct ChoixRayon: View {
    struct Ligne: Identifiable, Hashable { let id: String; let nom: String; let nombre: Int }
    let titre: String
    /// Clé des derniers choix, propre à chaque onglet.
    let memoire: String
    let lignes: [Ligne]
    @Binding var choix: String?
    @Environment(\.dismiss) private var fermer
    @State private var recherche = ""
    @State private var derniers: [String] = []

    var body: some View {
        let l = recherche.isEmpty ? lignes : lignes.filter { $0.nom.correspond(a: recherche) }
        NavigationStack {
            List {
                let r = derniers.compactMap { d in lignes.first { $0.id == d } }
                if recherche.isEmpty, lignes.count > 12, !r.isEmpty { Section("Derniers choix") { ForEach(r) { ligne($0, "dernier-") } }.listRowBackground(Color.carte) }
                Section { ForEach(l) { ligne($0, "rayon-") } } header: { if recherche.isEmpty, lignes.count > 12 { Text("Toutes") } }.listRowBackground(Color.carte)
            }
            .overlay { if l.isEmpty { Vide(icone: "magnifyingglass", titre: "Aucune catégorie", texte: "Essaie un autre mot.") } }
            .searchable(text: $recherche, placement: .navigationBarDrawer(displayMode: .always), prompt: "Chercher une catégorie").autocorrectionDisabled()
            .scrollContentBackground(.hidden).background { FondAura() }.navigationTitle(titre).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { fermer() } } }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .onAppear { derniers = UserDefaults.standard.stringArray(forKey: "rayons." + memoire) ?? [] }
    }
    private func ligne(_ x: Ligne, _ prefixe: String) -> some View {
        Button {
            UserDefaults.standard.set(Array(([x.id] + derniers.filter { $0 != x.id }).prefix(5)), forKey: "rayons." + memoire)
            choix = x.id; fermer()
        } label: {
            HStack(spacing: 10) {
                Text(x.nom).foregroundStyle(.white).lineLimit(2)
                Spacer(minLength: 8)
                Text(x.nombre.formatted(.number.locale(Locale(identifier: "fr_FR")))).font(.subheadline.monospacedDigit()).foregroundStyle(.white.opacity(0.5))
                if choix == x.id { Image(systemName: "checkmark").font(.subheadline.weight(.bold)).foregroundStyle(Color.turquoise) }
            }.contentShape(Rectangle())
        }.accessibilityIdentifier(prefixe + x.id).accessibilityAddTraits(choix == x.id ? .isSelected : [])
    }
}
/// Rond posé au bout d'une rangée de filtres.
struct BoutFiltres: View {
    let icone: String
    var actif = false
    var body: some View {
        Image(systemName: icone).font(.subheadline.weight(.bold)).foregroundStyle(.white.opacity(0.9)).frame(width: 38, height: 38)
            .background(actif ? AnyShapeStyle(LinearGradient.aura.opacity(0.32)) : AnyShapeStyle(Color.white.opacity(0.08)), in: Circle())
            .overlay { Circle().strokeBorder(actif ? AnyShapeStyle(LinearGradient.aura) : AnyShapeStyle(Color.white.opacity(0.10)), lineWidth: actif ? 1.5 : 1) }
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}
/// Déjà vu, ou entamé : visible d'un coup d'œil dans une grille.
struct Repere: View {
    let oeuvre: Oeuvre
    @Environment(Magasin.self) private var magasin
    var body: some View {
        if magasin.vus.contains(oeuvre.id) {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .black)).foregroundStyle(.white).frame(width: 22, height: 22).background(.black.opacity(0.65), in: Circle()).overlay { Circle().strokeBorder(Color.turquoise, lineWidth: 1.5) }
                .padding(6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if let v = magasin.entames[oeuvre.id] {
            Barre(valeur: v, hauteur: 4).padding(.horizontal, 8).padding(.bottom, 7).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}
