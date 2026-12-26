<p align="center">
  <img src="docs/logo.png" width="112" alt="">
</p>

<h1 align="center">Aura</h1>

<p align="center">Lecteur IPTV pour iPhone, compatible Xtream Codes.</p>

<p align="center">
  <a href="https://github.com/Feunneck/aura-ios/actions/workflows/compiler.yml"><img src="https://github.com/Feunneck/aura-ios/actions/workflows/compiler.yml/badge.svg" alt="Compilation"></a>
</p>

<p align="center">
  <a href="https://github.com/Feunneck/aura-ios/raw/resultats/Aura.ipa">Télécharger l'IPA</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#compiler">Compiler</a> ·
  <a href="https://github.com/Feunneck/aura-ios/issues">Signaler un bug</a>
</p>

<p align="center">
  <img src="docs/accueil.webp" width="24%" alt="Accueil">
  <img src="docs/chaine.webp" width="24%" alt="Lecture d'une chaîne">
  <img src="docs/films.webp" width="24%" alt="Films">
  <img src="docs/serie.webp" width="24%" alt="Fiche d'une série">
</p>

> [!NOTE]
> Aura est un lecteur. Il n'y a ni chaîne, ni playlist, ni abonnement dedans : il faut le tien.

## Fonctionnalités

* Une seule entrée par chaîne, même si le fournisseur la propose en SD, HD, FHD et 4K. La qualité se change dans le lecteur.
* Guide des programmes, replay, pause du direct
* Films et séries avec reprise de lecture, épisodes vus et « Ma liste »
* Téléchargements pour regarder hors ligne
* Chromecast, AirPlay, image dans l'image et mini-lecteur
* AVPlayer par défaut, VLC pour les formats qu'iOS ne lit pas
* Sous-titres OpenSubtitles et saut du générique
* Calendrier foot, rugby, basket et F1 avec la chaîne de diffusion, et rappels
* Widgets pour l'écran d'accueil et l'écran verrouillé
* Affiches, notes et tendances via TMDB (clé gratuite à ajouter dans les réglages)

<details>
<summary>Plus de captures</summary>
<br>
<p align="center">
  <img src="docs/sport.webp" width="30%" alt="Calendrier sportif">
  <img src="docs/chromecast.webp" width="30%" alt="Télécommande Chromecast">
  <img src="docs/widgets.webp" width="30%" alt="Widgets">
</p>
<p align="center">
  <img src="docs/plein-ecran.webp" width="92%" alt="Plein écran avec la liste des chaînes">
</p>
</details>

Les captures viennent du mode démo, avec des titres et des chaînes inventés.

## Installation

iOS 18 minimum. L'appli n'est pas sur l'App Store, elle s'installe avec [AltStore](https://altstore.io) :

1. Télécharge [Aura.ipa](https://github.com/Feunneck/aura-ios/raw/resultats/Aura.ipa).
2. Dans AltStore, va dans *My Apps*, touche *+* et ouvre le fichier.
3. Choisis *Keep App Extensions* si AltStore pose la question. Sans ça, pas de widgets.

Avec un compte Apple gratuit, la signature expire au bout de 7 jours et AltStore doit la renouveler.

Pas d'abonnement sous la main ? L'écran de connexion a un mode démo.

## Compiler

Il faut un Mac avec Xcode et [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
git clone https://github.com/Feunneck/aura-ios.git
cd aura-ios
# décompresser MobileVLCKit.xcframework dans Vendor/ (lien dans .github/workflows/compiler.yml)
Decodeur/ffmpeg.sh
xcodegen generate
open Aura.xcodeproj
```

Sans Mac, fais un fork et active les Actions dessus : GitHub compile l'appli à chaque push et dépose l'IPA sur la branche `resultats`.

## Où vont tes identifiants

Dans le trousseau de l'iPhone. L'appli les envoie à ton serveur, et c'est tout. Il n'y a pas de compte à créer, pas de pub et pas de statistiques.

Deux limites à connaître :

* Beaucoup de fournisseurs n'ont que du `http`. Dans ce cas, l'identifiant et le mot de passe passent en clair sur le réseau.
* AirPlay peut donner l'adresse du flux à la télé. Pour le Chromecast, la vidéo passe par l'iPhone, sauf si tu changes le réglage.

> [!WARNING]
> Si tu ouvres une issue, retire l'adresse de ton serveur et tes identifiants des captures et des journaux.

## Crédits

[VLCKit](https://code.videolan.org/videolan/VLCKit) (LGPL 2.1), [FFmpeg](https://ffmpeg.org) (LGPL 2.1, décodeurs de son seulement, construits par `Decodeur/ffmpeg.sh`), [Google Cast SDK](https://developers.google.com/cast), [TMDB](https://www.themoviedb.org), [OpenSubtitles](https://www.opensubtitles.com), TheIntroDB.

This product uses the TMDB API but is not endorsed or certified by TMDB.
