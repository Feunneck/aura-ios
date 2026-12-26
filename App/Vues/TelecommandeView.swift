import SwiftUI

/// Barre posée au-dessus des onglets tant que la télé joue quelque chose.
struct BarreTele: View {
    @Environment(Diffusion.self) private var diffusion
    @Environment(Lecteur.self) private var lecteur
    @Environment(Navigation.self) private var navigation
    var body: some View {
        // Place gardée pour le mini-lecteur, qui flotte au-dessus de tous les onglets.
        if lecteur.mini { Color.clear.frame(height: MiniLecteur.hauteur + 8).allowsHitTesting(false).onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { if $0 > 0, !navigation.clavier, abs($0 - navigation.basMini) > 0.5 { navigation.basMini = $0 } } }
        else if diffusion.connecte, let m = diffusion.media {
            HStack(spacing: 12) {
                Button { diffusion.telecommande = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "tv.and.mediabox").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.turquoise)
                        VStack(alignment: .leading, spacing: 1) { Text(m.titre).font(.subheadline.weight(.bold)).lineLimit(1); Text("Sur \(diffusion.appareil)").font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1) }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if diffusion.etat == .chargement { ProgressView() }
                else { Button { diffusion.pauseOuLecture() } label: { Image(systemName: diffusion.icone).font(.title3).frame(width: 44, height: 44) }.buttonStyle(.plain).accessibilityLabel(diffusion.geste) }
            }
            .padding(.leading, 18).padding(.trailing, 10).frame(height: 58).verre().padding(.horizontal, 12).padding(.bottom, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Le temps, à part : lui seul se redessine chaque seconde.
private struct TempsTele: View {
    @Environment(Diffusion.self) private var diffusion
    @State private var cible: Double?
    var body: some View {
        if let d = diffusion.duree {
            let p = cible ?? diffusion.position
            VStack(spacing: 4) {
                Glissiere(valeur: p / d) { cible = $0 * d } fin: { diffusion.allerA($0 * d); cible = nil }
                    .accessibilityElement().accessibilityLabel("Position").accessibilityValue(Int(p).horloge).accessibilityAdjustableAction { diffusion.sauter($0 == .increment ? 10 : -10) }
                HStack { Text(Int(p).horloge); Spacer(); Text("-" + Int(d - p).horloge) }.font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.75))
            }
        }
    }
}

struct TelecommandeView: View {
    @Environment(Magasin.self) private var magasin
    @Environment(Lecteur.self) private var lecteur
    @Environment(Diffusion.self) private var diffusion
    @Environment(\.dismiss) private var fermer
    @State private var teinte = Color.carte
    @State private var volume: Double?

    var body: some View {
        VStack(spacing: 22) {
            HStack {
                Button { fermer() } label: { Image(systemName: "chevron.down").font(.title3.weight(.bold)).frame(width: 44, height: 44) }.accessibilityLabel("Réduire")
                Spacer()
                Text("Sur \(diffusion.appareil)").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                Spacer()
                BoutonDiffusion().frame(width: 44, height: 44)
            }
            if let m = diffusion.media { contenu(m) } else { Spacer() }
        }
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 20).foregroundStyle(.white)
        .background { LinearGradient(colors: [teinte, .anthracite], startPoint: .top, endPoint: .bottom).ignoresSafeArea() }
        .presentationDetents([.large])
    }
    @ViewBuilder private func contenu(_ m: Media) -> some View {
        Spacer(minLength: 0)
        if let p = m.poste { LogoChaine(poste: p, largeur: 210, hauteur: 140).onAppear { teinte = .violet.opacity(0.45) } }
        else { Affiche(image: m.image, titre: m.titre, graine: abs(m.id.hashValue % 900), cote: 330, ratio: 2 / 3, titreVisible: false, couleur: $teinte).aspectRatio(2 / 3, contentMode: .fit).frame(maxHeight: 330).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).shadow(color: .black.opacity(0.5), radius: 24, y: 12) }
        VStack(spacing: 5) {
            Text(m.titre).font(.system(size: 26, weight: .black, design: .rounded)).multilineTextAlignment(.center).lineLimit(2)
            Text(m.sousTitre).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        }
        Spacer(minLength: 0)
        if case .erreur(let e) = diffusion.etat {
            VStack(spacing: 12) {
                Text(e).font(.subheadline).multilineTextAlignment(.center)
                HStack {
                    BoutonLecture(texte: "Réessayer", icone: "arrow.clockwise") { diffusion.reessayer() }
                    if !m.flux.isEmpty { Button("Lire ici") { diffusion.deconnecter(); Task { try? await Task.sleep(for: .seconds(1)); lecteur.ouvrir(m, a: diffusion.position) } }.font(.headline).frame(maxWidth: .infinity, minHeight: 50).background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 14)) }
                }
            }
        } else {
            if let n = diffusion.compte, let e = m.suivant {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) { Text("Épisode suivant dans \(n) s").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7)); Text("\(e.code) · \(e.titre)").font(.subheadline.weight(.bold)).lineLimit(1) }
                    Spacer(minLength: 0)
                    Button("Annuler") { diffusion.annulerSuite() }.font(.subheadline.weight(.semibold)).frame(minWidth: 88, minHeight: 44).background(.white.opacity(0.16), in: Capsule())
                }.padding(12).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
            }
            TempsTele()
            HStack(spacing: 40) {
                touche("gobackward.10", "Reculer", 30) { diffusion.sauter(-10) }.opacity(diffusion.duree == nil ? 0 : 1)
                Button { diffusion.pauseOuLecture() } label: {
                    Group { if diffusion.etat == .chargement { ProgressView().tint(.black) } else { Image(systemName: diffusion.icone).font(.system(size: 30, weight: .bold)) } }
                        .foregroundStyle(.black).frame(width: 78, height: 78).background(.white, in: Circle())
                }.buttonStyle(Enfonce()).accessibilityLabel(diffusion.geste)
                touche("goforward.10", "Avancer", 30) { diffusion.sauter(10) }.opacity(diffusion.duree == nil ? 0 : 1)
            }
            HStack(spacing: 12) {
                Image(systemName: "speaker.fill").foregroundStyle(.white.opacity(0.6))
                Glissiere(valeur: volume ?? Double(diffusion.volume)) { volume = $0 } fin: { diffusion.regler(Float($0)); volume = nil }.accessibilityElement().accessibilityLabel("Volume").accessibilityValue("\(Int(diffusion.volume * 100)) %").accessibilityAdjustableAction { diffusion.regler(min(1, max(0, diffusion.volume + ($0 == .increment ? 0.05 : -0.05)))) }
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.white.opacity(0.6))
            }.font(.footnote)
            HStack(spacing: 14) {
                if diffusion.pistes.count > 1 || !diffusion.textes.isEmpty {
                    Menu {
                        if diffusion.pistes.count > 1 { Section("Langue") { ForEach(diffusion.pistes) { choix($0, diffusion.pistes) } } }
                        if !diffusion.textes.isEmpty { Section("Sous-titres") { Button("Aucun") { diffusion.activer(nil, parmi: diffusion.textes) }; ForEach(diffusion.textes) { choix($0, diffusion.textes) } } }
                    } label: { Label("Langues", systemImage: "captions.bubble").frame(minHeight: 44) }
                }
                if m.suivant != nil { Button { Jouer(magasin: magasin, lecteur: lecteur, diffusion: diffusion).suivant(m) } label: { Label("Épisode suivant", systemImage: "forward.end.fill").frame(minHeight: 44) } }
                Button(role: .destructive) { diffusion.deconnecter() } label: { Label("Arrêter", systemImage: "stop.fill").frame(minHeight: 44) }.tint(Color.direct)
            }.font(.subheadline.weight(.semibold))
            if let d = diffusion.debit { Text(d).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.orange) }
            if diffusion.parIPhone { Text(diffusion.fichier ? "La télé lit le film téléchargé sur ton iPhone. Tu peux le verrouiller, sans fermer Aura ni quitter le Wi-Fi." : "La vidéo passe par ton iPhone. Tu peux le verrouiller, sans fermer Aura ni quitter le Wi-Fi.").font(.caption).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center) }
        }
    }
    private func choix(_ p: Piste, _ l: [Piste]) -> some View {
        Button { diffusion.activer(p, parmi: l) } label: { if diffusion.actives.contains(p.id) { Label(p.nom, systemImage: "checkmark") } else { Text(p.nom) } }
    }
    private func touche(_ i: String, _ n: String, _ t: CGFloat, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: i).font(.system(size: t, weight: .semibold)).frame(width: 60, height: 60) }.buttonStyle(Enfonce()).accessibilityLabel(n)
    }
}
