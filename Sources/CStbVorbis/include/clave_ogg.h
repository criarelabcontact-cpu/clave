#ifndef CLAVE_OGG_H
#define CLAVE_OGG_H

// Uma capa fina sobre o stb_vorbis (decodificador de Ogg Vorbis de domínio público, de Sean Barrett),
// para o Swift não precisar conhecer os tipos dele. O arquivo stb_vorbis.c está aqui sem alteração.

typedef struct ClaveOgg ClaveOgg;

/// Abre um arquivo Ogg Vorbis. Devolve NULL se não for Vorbis ou estiver ilegível.
ClaveOgg *clave_ogg_open(const char *path);
int clave_ogg_channels(const ClaveOgg *ogg);
unsigned int clave_ogg_sample_rate(const ClaveOgg *ogg);
/// Total de quadros do arquivo (0 se não der para saber).
unsigned int clave_ogg_total_frames(ClaveOgg *ogg);
/// Lê amostras de 16 bits intercaladas, já no número de canais pedido. Devolve quantos quadros leu (0 no fim).
int clave_ogg_read(ClaveOgg *ogg, int channels, short *buffer, int shorts);
int clave_ogg_comment_count(ClaveOgg *ogg);
/// O comentário de índice dado, no formato "NOME=valor". NULL se o índice não existir.
const char *clave_ogg_comment(ClaveOgg *ogg, int index);
void clave_ogg_close(ClaveOgg *ogg);

#endif
