import ImageIO
import SwiftUI

/// Images réduites à la taille affichée, gardées en mémoire et sur l'iPhone.
final class Images: @unchecked Sendable {
    static let partage = Images()
    private let memoire = NSCache<NSString, UIImage>()
    private let couleurs = NSCache<NSString, UIColor>()
    private let session: URLSession

    private init() {
        memoire.totalCostLimit = 120_000_000
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 8_000_000, diskCapacity: 400_000_000, directory: URL.cachesDirectory.appending(path: "affiches"))
        // Une affiche ne change pas : inutile de redemander au serveur.
        c.requestCachePolicy = .returnCacheDataElseLoad
        c.httpMaximumConnectionsPerHost = 8
        c.timeoutIntervalForRequest = 15
        session = URLSession(configuration: c)
    }
    /// Déconnexion : les adresses d'affiches peuvent porter le nom du serveur.
    func vider() { memoire.removeAllObjects(); verrou.withLock { echecs = [:] }; session.configuration.urlCache?.removeAllCachedResponses() }
    /// Le site d'affiches le plus courant propose plusieurs largeurs : on demande la plus petite qui suffit.
    static func adapter(_ s: String, _ pixels: CGFloat) -> String {
        guard s.contains("image.tmdb.org/t/p/") else { return s }
        let taille = pixels <= 460 ? "w342" : pixels <= 920 ? "w780" : "w1280"
        return s.replacingOccurrences(of: #"/t/p/[^/]+/"#, with: "/t/p/\(taille)/", options: .regularExpression)
    }
    private func cle(_ s: String, _ pixels: CGFloat) -> NSString { "\(Int(pixels))|\(s)" as NSString }
    func connue(_ s: String?, _ pixels: CGFloat) -> UIImage? { s.flatMap { memoire.object(forKey: cle($0, pixels)) } }

    // Une adresse morte n'est pas redemandée à chaque passage : elle ferait attendre les bonnes.
    private let verrou = NSLock()
    private var echecs: [String: Date] = [:]
    func ratee(_ s: String?) -> Bool {
        guard let s else { return false }
        return verrou.withLock { echecs[s].map { $0 > .now } ?? false }
    }
    /// Affiche introuvable : une heure. Serveur lent ou en panne : deux minutes, le réseau peut revenir.
    private func noterEchec(_ s: String, _ duree: Double) { verrou.withLock { if echecs.count > 2000 { echecs = [:] }; echecs[s] = .now.addingTimeInterval(duree) } }
    func oublierEchecs() { verrou.withLock { echecs = [:] } }

    func charger(_ s: String, _ pixels: CGFloat, largeur: CGFloat? = nil, rogner: Bool = false) async -> UIImage? {
        if let i = connue(s, pixels) { return i }
        if ratee(s) { return nil }
        var sur = true
        for a in Set([Self.adapter(s, largeur ?? pixels), s]).sorted(by: { x, _ in x != s }) {
            guard let u = URL(string: a) else { continue }
            do {
                let (d, r) = try await session.data(from: u)
                if Task.isCancelled { return nil }
                let code = (r as? HTTPURLResponse)?.statusCode ?? 200
                if code >= 500 || code == 429 || code == 408 { sur = false }
                guard (200..<300).contains(code), let i = Self.reduire(d, pixels).map({ rogner ? Self.rogner($0) : $0 }) else { continue }
                memoire.setObject(i, forKey: cle(s, pixels), cost: Int(i.size.width * i.size.height * i.scale * i.scale * 4))
                return i
            } catch {
                // Défilement rapide ou réseau coupé : l'affiche n'y est pour rien.
                let c = (error as? URLError)?.code
                if Task.isCancelled || c == .cancelled || c == .notConnectedToInternet || c == .networkConnectionLost || c == .dataNotAllowed { return nil }
                sur = false
            }
        }
        noterEchec(s, sur ? 3600 : 120)
        return nil
    }
    private static func reduire(_ d: Data, _ pixels: CGFloat) -> UIImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels]
        return CGImageSourceCreateThumbnailAtIndex(s, 0, o as CFDictionary).map { UIImage(cgImage: $0) }
    }
    /// Beaucoup de logos arrivent au milieu d'un grand vide transparent : on garde seulement le dessin.
    static func rogner(_ i: UIImage) -> UIImage {
        guard let cg = i.cgImage else { return i }
        let l = cg.width, h = cg.height
        guard l > 8, h > 8 else { return i }
        var p = [UInt8](repeating: 0, count: l * h)
        guard let x = CGContext(data: &p, width: l, height: h, bitsPerComponent: 8, bytesPerRow: l, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return i }
        x.draw(cg, in: CGRect(x: 0, y: 0, width: l, height: h))
        var g = l, d = -1, haut = h, bas = -1
        for y in 0..<h { for c in 0..<l where p[y * l + c] > 24 { g = min(g, c); d = max(d, c); haut = min(haut, y); bas = max(bas, y) } }
        guard d - g > 4, bas - haut > 4, (d - g + 1) * (bas - haut + 1) < l * h * 9 / 10 else { return i }
        return cg.cropping(to: CGRect(x: g, y: haut, width: d - g + 1, height: bas - haut + 1)).map { UIImage(cgImage: $0) } ?? i
    }
    /// Couleur dominante, assombrie, pour teinter le fond derrière une affiche.
    func teinte(_ i: UIImage, _ cle: String) -> Color {
        if let c = couleurs.object(forKey: cle as NSString) { return Color(c) }
        var p: [UInt8] = [0, 0, 0, 0]
        guard let cg = i.cgImage, let x = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .carte }
        x.interpolationQuality = .medium; x.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
        UIColor(red: CGFloat(p[0]) / 255, green: CGFloat(p[1]) / 255, blue: CGFloat(p[2]) / 255, alpha: 1).getHue(&h, saturation: &s, brightness: &b, alpha: nil)
        let c = UIColor(hue: h, saturation: min(0.75, s * 1.4), brightness: min(0.42, max(0.24, b)), alpha: 1)
        couleurs.setObject(c, forKey: cle as NSString)
        return Color(c)
    }
}

/// Affiche ou vignette ; sans image, une illustration dessinée à partir du titre.
struct Affiche: View {
    let image: String?
    let titre: String
    let graine: Int
    /// Plus grand côté, en points.
    var cote: CGFloat = 170
    /// Largeur sur hauteur, pour une affiche en hauteur.
    var ratio: CGFloat = 1
    var titreVisible = true
    var couleur: Binding<Color>? = nil
    @State private var chargee: UIImage?
    @State private var pour: String?
    @State private var ratee = false
    @Environment(\.displayScale) private var echelle

    private var pixels: CGFloat { cote * min(echelle, 3) }
    var body: some View {
        let i = (pour == image ? chargee : nil) ?? Images.partage.connue(image, pixels)
        Color.carte.overlay {
            if let i { Image(uiImage: i).resizable().scaledToFill().transition(.opacity) }
            // Fond neutre pendant le chargement : l'illustration ne sert qu'aux titres sans affiche.
            else if ratee || Images.partage.ratee(image) || image?.hasPrefix("http") != true { Illustration(graine: graine, titre: titreVisible ? titre : "") }
        }
        .clipped()
        // Le réseau revient : ce qui manquait est redemandé sans toucher l'écran.
        .task(id: "\(image ?? "")|\(Reseau.partage.enLigne)") {
            if ratee { ratee = false }
            guard let image, image.hasPrefix("http") else { chargee = nil; couleur?.wrappedValue = Illustration.teinte(graine); return }
            let deja = Images.partage.connue(image, pixels)
            guard let i = await Images.partage.charger(image, pixels, largeur: pixels * ratio) else { if !Task.isCancelled { withAnimation { ratee = true }; couleur?.wrappedValue = Illustration.teinte(graine) }; return }
            withAnimation(deja == nil ? .easeOut(duration: 0.25) : nil) { chargee = i; pour = image }
            if let couleur { let t = await Task.detached(priority: .userInitiated, operation: { Images.partage.teinte(i, image) }).value; withAnimation(.easeOut(duration: 0.4)) { couleur.wrappedValue = t } }
        }
        .accessibilityHidden(true)
    }
}

/// Paysage abstrait, toujours le même pour un même titre.
struct Illustration: View {
    let graine: Int
    let titre: String
    static func palette(_ g: Int) -> (Color, Color, Color) {
        let h = Double((g &* 83) & 0xFFFF).truncatingRemainder(dividingBy: 360) / 360
        return (Color(hue: h, saturation: 0.62, brightness: 0.30), Color(hue: (h + 0.09).truncatingRemainder(dividingBy: 1), saturation: 0.58, brightness: 0.72), Color(hue: (h + 0.17).truncatingRemainder(dividingBy: 1), saturation: 0.40, brightness: 0.98))
    }
    static func teinte(_ g: Int) -> Color { palette(g).0 }

    var body: some View {
        let (sombre, moyen, clair) = Self.palette(graine), g = abs(graine)
        GeometryReader { geo in
            Canvas(opaque: true) { c, t in
                c.fill(Path(CGRect(origin: .zero, size: t)), with: .linearGradient(Gradient(colors: [sombre, moyen, clair]), startPoint: .zero, endPoint: CGPoint(x: t.width * 0.3, y: t.height)))
                let r = min(t.width, t.height) * (0.20 + Double(g % 4) * 0.04)
                let centre = CGPoint(x: t.width * (0.28 + Double(g % 5) * 0.11), y: t.height * (0.26 + Double(g % 3) * 0.05))
                let disque = Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r))
                c.fill(disque, with: .linearGradient(Gradient(colors: [.white.opacity(0.95), clair.opacity(0.7)]), startPoint: CGPoint(x: centre.x, y: centre.y - r), endPoint: CGPoint(x: centre.x, y: centre.y + r)))
                if g % 3 == 1 {
                    let ombre = Path(ellipseIn: CGRect(x: centre.x - r * 0.55, y: centre.y - r * 1.1, width: 2 * r, height: 2 * r))
                    c.drawLayer { l in l.clip(to: disque); l.fill(ombre, with: .color(moyen)) }
                }
                for k in 0..<3 {
                    let base = t.height * (0.56 + Double(k) * 0.13), a = t.height * (0.11 - Double(k) * 0.02)
                    var p = Path(); p.move(to: CGPoint(x: 0, y: t.height))
                    for x in stride(from: 0.0, through: 1.0, by: 0.02) {
                        let f = Double(g % 7 + 3) * 0.7 + Double(k) * 1.3
                        let crete = g % 2 == 0 ? abs(sin(x * f * 1.7 + Double(k * 2 + g % 5))) : 0.5 + 0.5 * sin(x * f * 2 + Double(k + g % 6))
                        p.addLine(to: CGPoint(x: x * t.width, y: base - a * crete))
                    }
                    p.addLine(to: CGPoint(x: t.width, y: t.height)); p.closeSubpath()
                    c.fill(p, with: .color(sombre.opacity([0.45, 0.72, 0.96][k])))
                }
            }
            if !titre.isEmpty {
                Text(titre).font(.system(size: max(11, min(geo.size.width * 0.125, geo.size.height * 0.16)), weight: .black, design: .rounded))
                    .foregroundStyle(.white).lineLimit(3).minimumScaleFactor(0.7).padding(geo.size.width * 0.08)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
            }
        }
    }
}

/// Logo de chaîne ; à défaut, son nom sur une couleur qui lui est propre.
struct LogoChaine: View {
    let poste: Poste
    var largeur: CGFloat = 76
    var hauteur: CGFloat = 52
    @State private var image: UIImage?
    /// L'adresse d'où vient `image` : après un zap, le logo d'avant ne reste pas sur la nouvelle chaîne.
    @State private var pour: String?

    var body: some View {
        let i = (pour == poste.logo ? image : nil) ?? Images.partage.connue(poste.logo, 401)
        ZStack {
            RoundedRectangle(cornerRadius: hauteur * 0.24, style: .continuous).fill(i == nil ? AnyShapeStyle(teinte.gradient) : AnyShapeStyle(Color.white.opacity(0.09)))
            if let i { Image(uiImage: i).resizable().scaledToFit().padding(hauteur * 0.14) }
            else { Text(initiales).font(.system(size: hauteur * 0.36, weight: .heavy, design: .rounded)).foregroundStyle(.white) }
        }
        .frame(width: largeur, height: hauteur).accessibilityHidden(true)
        .task(id: "\(poste.logo ?? "")|\(Reseau.partage.enLigne)") { if let l = poste.logo, let x = await Images.partage.charger(l, 401, rogner: true) { image = x; pour = l } }
    }
    private var initiales: String {
        let mots = poste.nom.split(separator: " ")
        return mots.count > 1 ? mots.prefix(2).compactMap(\.first).map(String.init).joined().uppercased() : String(poste.nom.prefix(3)).uppercased()
    }
    private var teinte: Color { Self.teinte(poste) }
    static func teinte(_ poste: Poste) -> Color { Color(hue: Double((poste.id &* 47) % 360) / 360, saturation: 0.5, brightness: 0.55) }
}
