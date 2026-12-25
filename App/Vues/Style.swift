import SwiftUI

extension Color {
    static let anthracite = Color(red: 0.045, green: 0.05, blue: 0.066)
    static let carte = Color(red: 0.115, green: 0.122, blue: 0.150)
    static let violet = Color(red: 0.55, green: 0.38, blue: 0.98)
    static let turquoise = Color(red: 0.22, green: 0.85, blue: 0.80)
    static let direct = Color(red: 0.98, green: 0.27, blue: 0.36)
}
extension LinearGradient {
    static let aura = LinearGradient(colors: [.violet, .turquoise], startPoint: .topLeading, endPoint: .bottomTrailing)
    /// Plus profond que le dégradé du logo : un texte blanc y reste lisible d'un bout à l'autre.
    static let bouton = LinearGradient(colors: [Color(red: 0.48, green: 0.30, blue: 0.95), Color(red: 0.05, green: 0.50, blue: 0.55)], startPoint: .leading, endPoint: .trailing)
}
extension View {
    /// Verre d'iOS 26 quand il existe, matière translucide sinon.
    @ViewBuilder func verre(_ forme: some Shape = Capsule()) -> some View {
        if #available(iOS 26, *) { glassEffect(.regular, in: forme) } else { background(.ultraThinMaterial, in: forme) }
    }
    /// Carte posée sur le fond : un contour fin qui accroche la lumière en haut.
    func surface(_ rayon: CGFloat = 16, _ fond: Color = .carte.opacity(0.72)) -> some View {
        background(fond, in: RoundedRectangle(cornerRadius: rayon, style: .continuous)).contour(rayon)
    }
    func contour(_ rayon: CGFloat) -> some View {
        overlay { RoundedRectangle(cornerRadius: rayon, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(0.17), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false) }
    }
    /// Titre en petit, et barre pleine dès que le contenu passe dessous.
    func barrePleine() -> some View { modifier(BarrePleine()) }
    func titreSection() -> some View { font(.system(.title3, design: .rounded, weight: .bold)) }
}

private struct BarrePleine: ViewModifier {
    @State private var defile = false
    func body(content: Content) -> some View {
        content.navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.anthracite, for: .navigationBar).toolbarBackground(defile ? .visible : .hidden, for: .navigationBar)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 8 } action: { _, x in withAnimation(.easeOut(duration: 0.2)) { defile = x } }
    }
}
struct FondAura: View {
    var body: some View { Aurore().ignoresSafeArea() }
}
private struct Aurore: View {
    var body: some View {
        // Violette à gauche, turquoise plus bas à droite.
        Color.anthracite
            .overlay { RadialGradient(colors: [.violet.opacity(0.27), .clear], center: .topLeading, startRadius: 0, endRadius: 440) }
            .overlay { RadialGradient(colors: [.turquoise.opacity(0.13), .clear], center: UnitPoint(x: 1.05, y: 0.24), startRadius: 0, endRadius: 330) }
    }
}
/// Le même fond, calé sur l'écran : un en-tête épinglé cache ce qui défile sans dessiner de bande.
struct FondCale: View {
    var body: some View {
        GeometryReader { g in
            let r = g.frame(in: .global), e = UIScreen.main.bounds.size
            Aurore().frame(width: e.width, height: e.height).offset(x: -r.minX, y: -r.minY)
        }.clipped().allowsHitTesting(false)
    }
}

struct LogoAura: View {
    var taille: CGFloat = 72
    var body: some View {
        Halo().fill(LinearGradient.halo, style: FillStyle(eoFill: true))
            .frame(width: taille, height: taille)
            .background { Halo().fill(LinearGradient.halo, style: FillStyle(eoFill: true)).blur(radius: taille * 0.05).opacity(0.4) }
            .accessibilityHidden(true)
    }
}
/// Le halo qui tourne pendant une attente.
struct HaloAttente: View {
    var taille: CGFloat = 46
    @Environment(\.accessibilityReduceMotion) private var calme
    @State private var tourne = false
    var body: some View {
        if calme { ProgressView().controlSize(.large).tint(.white) } else {
            LogoAura(taille: taille).rotationEffect(.degrees(tourne ? 360 : 0))
                .animation(.linear(duration: 1.3).repeatForever(autoreverses: false), value: tourne)
                .onAppear { tourne = true }.accessibilityHidden(false).accessibilityLabel("Chargement")
        }
    }
}
/// Rangée de filtres : celui qui est actif vient se placer au milieu.
struct RangeeFiltres<A: Hashable, C: View>: View {
    let actif: A
    var marge: CGFloat = 14
    @ViewBuilder let contenu: C
    var body: some View {
        ScrollViewReader { d in
            ScrollView(.horizontal) { HStack(spacing: 8) { contenu }.padding(.horizontal, marge) }
                .scrollIndicators(.hidden).frame(height: 46)
                // Les bords s'estompent : aucune pastille coupée net.
                .mask { HStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: marge); Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 22) } }
                .onChange(of: actif) { withAnimation(.snappy(duration: 0.35)) { d.scrollTo(actif, anchor: .center) } }
                .onAppear { d.scrollTo(actif, anchor: .center) }
        }
    }
}
/// Choix entre deux ou trois vues, avec la vue active en couleur.
struct Selecteur<T: Hashable>: View {
    let choix: [(T, String)]
    @Binding var actif: T
    @Namespace private var espace
    var body: some View {
        HStack(spacing: 2) {
            ForEach(choix, id: \.0) { x in
                Button { withAnimation(.snappy(duration: 0.28)) { actif = x.0 } } label: {
                    Text(x.1).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().foregroundStyle(.white.opacity(actif == x.0 ? 1 : 0.65)).padding(.horizontal, 14).frame(height: 32)
                        .background { if actif == x.0 { Capsule().fill(LinearGradient.bouton).matchedGeometryEffect(id: "actif", in: espace) } }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(actif == x.0 ? .isSelected : []).accessibilityIdentifier("vue-" + x.1)
            }
        }.padding(3).background(.white.opacity(0.08), in: Capsule())
    }
}

struct Etiquette: View {
    let texte: String
    var body: some View {
        Text(texte).font(.system(size: 10.5, weight: .heavy)).padding(.horizontal, 5).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.35), lineWidth: 1)).foregroundStyle(.white.opacity(0.85))
    }
}

struct Barre: View {
    let valeur: Double
    var hauteur: CGFloat = 5
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                Capsule().fill(LinearGradient.aura).frame(width: max(hauteur, g.size.width * min(1, valeur)))
            }
        }.frame(height: hauteur).accessibilityHidden(true)
    }
}

struct Pastille: View {
    let texte: String
    var icone: String? = nil
    let active: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) { if let icone { Image(systemName: icone).font(.caption.weight(.bold)) }; Text(texte).lineLimit(1) }
                .font(.subheadline.weight(.semibold)).padding(.horizontal, 15).frame(height: 38)
                .background(active ? AnyShapeStyle(LinearGradient.aura.opacity(0.32)) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
                .overlay { Capsule().strokeBorder(active ? AnyShapeStyle(LinearGradient.aura) : AnyShapeStyle(Color.white.opacity(0.10)), lineWidth: active ? 1.5 : 1) }.foregroundStyle(.white.opacity(active ? 1 : 0.8))
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Appui qui s'enfonce légèrement, comme une vraie touche.
struct Enfonce: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? 0.96 : 1).animation(.spring(duration: 0.25), value: c.isPressed)
    }
}

struct FondBouton: ViewModifier {
    func body(content: Content) -> some View {
        content.foregroundStyle(.white).background(LinearGradient.bouton, in: RoundedRectangle(cornerRadius: 15, style: .continuous)).contour(15)
            .shadow(color: .violet.opacity(0.35), radius: 12, y: 3)
    }
}
struct BoutonLecture: View {
    let texte: String
    var icone = "play.fill"
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(texte, systemImage: icone).font(.headline).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: 50).modifier(FondBouton())
        }.buttonStyle(Enfonce())
    }
}

struct Vide: View {
    let icone: String
    let titre: String
    let texte: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icone).font(.system(size: 40, weight: .light)).foregroundStyle(LinearGradient.aura).padding(.bottom, 4)
            Text(titre).font(.headline)
            Text(texte).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(36).frame(maxWidth: .infinity)
    }
}
