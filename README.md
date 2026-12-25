# Aura pour iPhone

Lecteur IPTV pour un abonnement Xtream personnel : chaînes en direct, films, séries, rediffusions et Chromecast. Aura ne fournit aucun contenu.

- `App/Modele` : compte, lecture du serveur, catalogue, favoris, reprises
- `App/Lecture` : lecteurs AVPlayer et VLC, Chromecast et son relais local
- `App/Vues` : écrans SwiftUI
- `Tests`, `UITests` : tests et captures automatiques avec des contenus de démonstration

Chaque envoi lance la compilation sur un Mac de GitHub. Le fichier `Aura.ipa`, les journaux et les captures arrivent sur la branche `resultats`.

Bibliothèques : VLCKit (LGPL 2.1, VideoLAN) et Google Cast SDK, téléchargées à la compilation.

Ne jamais mettre d'identifiants IPTV dans ce dépôt : ils se saisissent dans l'appli et restent dans le trousseau de l'iPhone.
