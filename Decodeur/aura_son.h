#ifndef AURA_SON_H
#define AURA_SON_H
#include <stdint.h>

/// Décode le son d'un film (Dolby, DTS, MP3, FLAC…) en stéréo 48 kHz. Repose sur FFmpeg (LGPL 2.1).
typedef struct AuraSon AuraSon;

/// `codec` est le nom Matroska, par exemple « A_EAC3 ». Rend NULL si ce son n'est pas connu.
AuraSon *aura_son_ouvrir(const char *codec, int frequence, int canaux, const uint8_t *prive, int taille);
/// Décode un paquet ; `*sortie` pointe des échantillons gauche et droite alternés, valables jusqu'au prochain appel.
/// Rend leur nombre par canal, 0 si le paquet n'a encore rien donné, -1 s'il est illisible.
int aura_son_decoder(AuraSon *s, const uint8_t *paquet, int taille, const float **sortie);
void aura_son_fermer(AuraSon *s);
int aura_son_connu(const char *codec);
#endif
