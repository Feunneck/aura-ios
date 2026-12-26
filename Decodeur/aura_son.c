#include "aura_son.h"
#include <libavcodec/avcodec.h>
#include <libavutil/channel_layout.h>
#include <libavutil/log.h>
#include <libavutil/mem.h>
#include <libavutil/opt.h>
#include <libswresample/swresample.h>
#include <string.h>

struct AuraSon {
    AVCodecContext *c;
    SwrContext *r;
    AVFrame *f;
    AVPacket *p;
    AVChannelLayout plan;
    int frequence, format;
    float *tampon;
    int place;
};

static enum AVCodecID trouver(const char *n) {
    static const struct { const char *nom; enum AVCodecID id; } l[] = {
        {"A_AC3", AV_CODEC_ID_AC3}, {"A_EAC3", AV_CODEC_ID_EAC3}, {"A_DTS", AV_CODEC_ID_DTS}, {"A_TRUEHD", AV_CODEC_ID_TRUEHD},
        {"A_MPEG/L3", AV_CODEC_ID_MP3}, {"A_MPEG/L2", AV_CODEC_ID_MP2}, {"A_FLAC", AV_CODEC_ID_FLAC}, {"A_OPUS", AV_CODEC_ID_OPUS}, {"A_VORBIS", AV_CODEC_ID_VORBIS}};
    for (size_t i = 0; i < sizeof l / sizeof *l; i++) if (!strncmp(n, l[i].nom, strlen(l[i].nom))) return l[i].id;
    return AV_CODEC_ID_NONE;
}
int aura_son_connu(const char *n) { enum AVCodecID i = trouver(n); return i != AV_CODEC_ID_NONE && avcodec_find_decoder(i) != NULL; }

AuraSon *aura_son_ouvrir(const char *codec, int frequence, int canaux, const uint8_t *prive, int taille) {
    av_log_set_level(AV_LOG_VERBOSE);
    const AVCodec *d = avcodec_find_decoder(trouver(codec));
    if (!d) return NULL;
    AuraSon *s = av_mallocz(sizeof *s);
    if (!s) return NULL;
    s->c = avcodec_alloc_context3(d); s->f = av_frame_alloc(); s->p = av_packet_alloc();
    if (!s->c || !s->f || !s->p) { aura_son_fermer(s); return NULL; }
    s->c->sample_rate = frequence; s->c->thread_count = 1;
    av_channel_layout_default(&s->c->ch_layout, canaux);
    if (taille > 0 && taille < 1 << 20 && (s->c->extradata = av_mallocz(taille + AV_INPUT_BUFFER_PADDING_SIZE))) { memcpy(s->c->extradata, prive, taille); s->c->extradata_size = taille; }
    if (avcodec_open2(s->c, d, NULL) < 0) { aura_son_fermer(s); return NULL; }
    return s;
}

static int regler(AuraSon *s) {
    AVFrame *f = s->f;
    if (s->r && s->frequence == f->sample_rate && s->format == f->format && !av_channel_layout_compare(&s->plan, &f->ch_layout)) return 0;
    swr_free(&s->r);
    AVChannelLayout stereo = AV_CHANNEL_LAYOUT_STEREO, source = {0};
    // Certains fichiers ne disent pas quel canal est lequel.
    if (f->ch_layout.order == AV_CHANNEL_ORDER_UNSPEC) av_channel_layout_default(&source, f->ch_layout.nb_channels); else av_channel_layout_copy(&source, &f->ch_layout);
    int e = swr_alloc_set_opts2(&s->r, &stereo, AV_SAMPLE_FMT_FLT, 48000, &source, f->format, f->sample_rate, 0, NULL);
    // Six canaux ramenés à deux dépassent vite le maximum.
    if (e >= 0 && source.nb_channels > 2) av_opt_set_double(s->r, "rematrix_volume", 0.7, 0);
    if (e >= 0) e = swr_init(s->r);
    av_channel_layout_uninit(&source);
    if (e < 0) { swr_free(&s->r); return e; }
    s->frequence = f->sample_rate; s->format = f->format;
    av_channel_layout_uninit(&s->plan);
    return av_channel_layout_copy(&s->plan, &f->ch_layout);
}

int aura_son_decoder(AuraSon *s, const uint8_t *paquet, int taille, const float **sortie) {
    if (taille <= 0 || av_new_packet(s->p, taille) < 0) return -1;
    memcpy(s->p->data, paquet, taille);
    int e = avcodec_send_packet(s->c, s->p), n = 0;
    av_packet_unref(s->p);
    if (e < 0 && e != AVERROR(EAGAIN)) return -1;
    while ((e = avcodec_receive_frame(s->c, s->f)) >= 0) {
        if (regler(s) < 0) { av_frame_unref(s->f); return -1; }
        int m = swr_get_out_samples(s->r, s->f->nb_samples) + 64;
        if (n + m > s->place) {
            float *t = av_realloc_array(s->tampon, n + m, 2 * sizeof(float));
            if (!t) { av_frame_unref(s->f); return -1; }
            s->tampon = t; s->place = n + m;
        }
        uint8_t *o = (uint8_t *)(s->tampon + 2 * n);
        int k = swr_convert(s->r, &o, m, (const uint8_t **)s->f->extended_data, s->f->nb_samples);
        av_frame_unref(s->f);
        if (k < 0) return -1;
        n += k;
    }
    *sortie = s->tampon;
    return e == AVERROR(EAGAIN) || e == AVERROR_EOF ? n : (n ? n : -1);
}

void aura_son_fermer(AuraSon *s) {
    if (!s) return;
    avcodec_free_context(&s->c); swr_free(&s->r); av_frame_free(&s->f); av_packet_free(&s->p); av_channel_layout_uninit(&s->plan);
    av_free(s->tampon); av_free(s);
}

int aura_aac_encoder(const float *sons, int images, uint8_t *sortie, int place, int *tailles) {
    av_log_set_level(AV_LOG_VERBOSE);
    const AVCodec *d = avcodec_find_encoder(AV_CODEC_ID_AAC);
    AVCodecContext *c = d ? avcodec_alloc_context3(d) : NULL;
    AVFrame *f = av_frame_alloc();
    AVPacket *p = av_packet_alloc();
    int n = 0, ecrit = 0, ok = c && f && p;
    if (ok) {
        c->sample_rate = 48000; c->sample_fmt = AV_SAMPLE_FMT_FLTP; c->bit_rate = 192000; c->thread_count = 1;
        c->ch_layout = (AVChannelLayout)AV_CHANNEL_LAYOUT_STEREO; c->time_base = (AVRational){1, 48000};
        ok = avcodec_open2(c, d, NULL) >= 0;
    }
    if (ok) {
        f->nb_samples = 1024; f->format = AV_SAMPLE_FMT_FLTP; f->sample_rate = 48000;
        ok = av_channel_layout_copy(&f->ch_layout, &c->ch_layout) >= 0 && av_frame_get_buffer(f, 0) >= 0;
    }
    for (int i = 0; ok && i <= images; i++) {
        if (i < images) {
            if (av_frame_make_writable(f) < 0) { ok = 0; break; }
            float *g = (float *)f->data[0], *r = (float *)f->data[1];
            for (int k = 0; k < 1024; k++) { g[k] = sons[2 * (i * 1024 + k)]; r[k] = sons[2 * (i * 1024 + k) + 1]; }
            f->pts = (int64_t)i * 1024;
        }
        if (avcodec_send_frame(c, i < images ? f : NULL) < 0) { ok = 0; break; }
        while (avcodec_receive_packet(c, p) >= 0) {
            if (n < images && ecrit + p->size <= place) { memcpy(sortie + ecrit, p->data, p->size); ecrit += p->size; tailles[n++] = p->size; }
            av_packet_unref(p);
        }
    }
    av_packet_free(&p); av_frame_free(&f); avcodec_free_context(&c);
    return ok ? n : -1;
}
