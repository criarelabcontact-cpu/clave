// Só as declarações do stb_vorbis entram aqui; a implementação é compilada em stb_vorbis.c.
#define STB_VORBIS_HEADER_ONLY
#include "stb_vorbis.c"
#include "clave_ogg.h"
#include <stdlib.h>

struct ClaveOgg {
    stb_vorbis *vorbis;
    stb_vorbis_info info;
};

ClaveOgg *clave_ogg_open(const char *path) {
    int error = 0;
    stb_vorbis *vorbis = stb_vorbis_open_filename(path, &error, NULL);
    if (!vorbis) return NULL;
    ClaveOgg *ogg = malloc(sizeof(ClaveOgg));
    if (!ogg) {
        stb_vorbis_close(vorbis);
        return NULL;
    }
    ogg->vorbis = vorbis;
    ogg->info = stb_vorbis_get_info(vorbis);
    return ogg;
}

int clave_ogg_channels(const ClaveOgg *ogg) { return ogg->info.channels; }

unsigned int clave_ogg_sample_rate(const ClaveOgg *ogg) { return ogg->info.sample_rate; }

unsigned int clave_ogg_total_frames(ClaveOgg *ogg) { return stb_vorbis_stream_length_in_samples(ogg->vorbis); }

int clave_ogg_read(ClaveOgg *ogg, int channels, short *buffer, int shorts) {
    return stb_vorbis_get_samples_short_interleaved(ogg->vorbis, channels, buffer, shorts);
}

int clave_ogg_comment_count(ClaveOgg *ogg) { return stb_vorbis_get_comment(ogg->vorbis).comment_list_length; }

const char *clave_ogg_comment(ClaveOgg *ogg, int index) {
    stb_vorbis_comment comment = stb_vorbis_get_comment(ogg->vorbis);
    if (index < 0 || index >= comment.comment_list_length) return NULL;
    return comment.comment_list[index];
}

void clave_ogg_close(ClaveOgg *ogg) {
    if (!ogg) return;
    stb_vorbis_close(ogg->vorbis);
    free(ogg);
}
