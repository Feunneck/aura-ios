import SwiftUI

/// La lecture continue en petit pendant qu'on parcourt l'appli. Un appui la rouvre en grand.
struct MiniLecteur: View {
    static let hauteur: CGFloat = 72
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Navigation.self) private var navigation
    @State private var programmes: [Programme] = []
    @State private var glisse: CGFloat = 0
    /// Un glissement vient d'avoir lieu : le bouton sous le doigt ne doit pas réagir.
    @State private var bouge = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if lecteur.mini, navigation.basMini > 0, let m = lecteur.media {
                barre(m).padding(.horizontal, 12).padding(.bottom, 8).frame(maxWidth: 560).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity).frame(height: max(0, navigation.basMini)).frame(maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in navigation.clavier = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in navigation.clavier = false }
        .animation(.snappy(duration: 0.3), value: lecteur.mini)
        .task(id: "\(lecteur.media?.id ?? "")-\(lecteur.mini)-\(Horloge.partage.tranche)") {
            glisse = 0
            guard lecteur.mini, lecteur.media?.enDirect == true, let p = lecteur.media?.poste else { programmes = []; return }
            programmes = magasin.programmesConnus(p)
            let l = await magasin.programmes(p)
            if !Task.isCancelled { programmes = l }
        }
        // L'écran verrouillé suit le programme, comme en plein écran.
        .onChange(of: actuel?.titre) { if lecteur.mini, var m = lecteur.media, m.enDirect, let t = actuel?.titre { m.sousTitre = t; lecteur.completer(m) } }
    }

    private var actuel: Programme? { let t = Horloge.partage.t; return programmes.first { $0.debut <= t && $0.fin > t } }
    private func barre(_ m: Media) -> some View {
        let p = m.enDirect ? actuel : nil
        return HStack(spacing: 11) {
            Button { if !bouge, lecteur.media != nil { lecteur.presente = true } } label: {
                HStack(spacing: 11) {
                    ZStack {
                        Color.black
                        HoteVideo(vue: lecteur.ecran ? nil : lecteur.moteur?.vue).allowsHitTesting(false)
                        if lecteur.etat == .attente { HaloAttente(taille: 22) }
                        if lecteur.pauseEnregistree { Image(systemName: "pause.fill").foregroundStyle(.white.opacity(0.8)) }
                    }.frame(width: 96, height: 54).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p?.titre ?? m.titre).font(.subheadline.weight(.bold)).lineLimit(1)
                        HStack(spacing: 5) {
                            if m.enDirect, !lecteur.enDiffere, !enPanne { Circle().fill(Color.direct).frame(width: 6, height: 6).accessibilityLabel("En direct") }
                            Text(detail(m, p)).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("mini-ouvrir").accessibilityHint("Ouvre le lecteur en grand")
            if enPanne { bouton("arrow.clockwise", "Réessayer") { lecteur.reessayer() } }
            else { bouton(lecteur.etat == .pause || lecteur.etat == .fini ? "play.fill" : "pause.fill", lecteur.etat == .pause ? "Lecture" : "Pause") { lecteur.pauseOuLecture() }.opacity(lecteur.enLecture ? 1 : 0.4).disabled(!lecteur.enLecture).accessibilityIdentifier("mini-pause") }
            Button { if !bouge { lecteur.arreter() } } label: { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white.opacity(0.8)).frame(width: 40, height: 44).contentShape(Rectangle()) }.buttonStyle(Enfonce()).accessibilityLabel("Arrêter la lecture").accessibilityIdentifier("mini-fermer")
        }
        .foregroundStyle(.white).padding(.leading, 9).padding(.trailing, 6).frame(height: Self.hauteur)
        .overlay(alignment: .bottom) { if let v = avance(m, p) { Barre(valeur: v, hauteur: 2.5).padding(.horizontal, 14).allowsHitTesting(false) } }
        .background(Color.carte.opacity(0.97), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(LinearGradient.aura.opacity(0.75), lineWidth: 1.2).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.45), radius: 14, y: 5)
        .offset(y: glisse)
        // Vers le haut, il s'ouvre ; vers le bas, il s'arrête.
        .simultaneousGesture(DragGesture(minimumDistance: 12)
            .onChanged { bouge = true; glisse = max(-18, min(46, $0.translation.height * 0.6)) }
            .onEnded { g in
                if g.translation.height < -36 { lecteur.presente = true } else if g.translation.height > 55 { lecteur.arreter() }
                withAnimation(.snappy) { glisse = 0 }
                Task { try? await Task.sleep(for: .milliseconds(150)); bouge = false }
            })
    }
    private var enPanne: Bool { if case .erreur = lecteur.etat { true } else { false } }
    private func detail(_ m: Media, _ p: Programme?) -> String {
        if case .erreur(let e) = lecteur.etat { return e.contains("ailleurs") ? "Abonnement utilisé ailleurs" : e.contains("terme") ? "Abonnement terminé" : "Ne répond pas" }
        if lecteur.etat == .attente, let i = lecteur.info { return i }
        if lecteur.enDiffere { return lecteur.etat == .pause ? "Direct en pause" : "En différé" }
        if m.enDirect { return p == nil ? "En direct" : m.poste?.nom ?? m.titre }
        return m.sousTitre
    }
    private func avance(_ m: Media, _ p: Programme?) -> Double? {
        if m.enDirect { return p?.avancement(a: Horloge.partage.t) }
        return lecteur.duree.map { $0 > 0 ? lecteur.position / $0 : 0 }
    }
    private func bouton(_ i: String, _ nom: String, _ f: @escaping () -> Void) -> some View {
        Button { if !bouge { f() } } label: {
            Image(systemName: i).font(.system(size: 16, weight: .bold)).frame(width: 40, height: 40).background(LinearGradient.bouton, in: Circle()).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()).contentTransition(.symbolEffect(.replace))
        }.buttonStyle(Enfonce()).accessibilityLabel(nom)
    }
}
