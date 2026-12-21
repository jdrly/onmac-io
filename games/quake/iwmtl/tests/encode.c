#include <FLAC/stream_encoder.h>
#include <math.h>
#include <ogg/ogg.h>
#include <opus.h>
#include <stdlib.h>
#include <string.h>
#include <vorbis/vorbisenc.h>

enum { FRAMES = 24000 };

static void check(int ok)
{
    if (!ok)
        exit(1);
}

static void pages(ogg_stream_state *stream, FILE *file, int flush)
{
    ogg_page page;
    while (flush ? ogg_stream_flush(stream, &page) : ogg_stream_pageout(stream, &page)) {
        check(fwrite(page.header, page.header_len, 1, file) == 1);
        check(fwrite(page.body, page.body_len, 1, file) == 1);
    }
}

static void vorbis(FILE *file, const float *tone)
{
    vorbis_info info;
    vorbis_comment comment;
    vorbis_dsp_state dsp;
    vorbis_block block;
    ogg_stream_state stream;
    ogg_packet packet, comments, codebooks;
    vorbis_info_init(&info);
    check(!vorbis_encode_init_vbr(&info, 1, 48000, 0.4f));
    vorbis_comment_init(&comment);
    check(!vorbis_analysis_init(&dsp, &info) && !vorbis_block_init(&dsp, &block) && !ogg_stream_init(&stream, 1));
    check(!vorbis_analysis_headerout(&dsp, &comment, &packet, &comments, &codebooks));
    ogg_stream_packetin(&stream, &packet);
    ogg_stream_packetin(&stream, &comments);
    ogg_stream_packetin(&stream, &codebooks);
    pages(&stream, file, 1);
    memcpy(vorbis_analysis_buffer(&dsp, FRAMES)[0], tone, FRAMES * sizeof(*tone));
    vorbis_analysis_wrote(&dsp, FRAMES);
    vorbis_analysis_wrote(&dsp, 0);
    while (vorbis_analysis_blockout(&dsp, &block) == 1) {
        vorbis_analysis(&block, NULL);
        vorbis_bitrate_addblock(&block);
        while (vorbis_bitrate_flushpacket(&dsp, &packet)) {
            ogg_stream_packetin(&stream, &packet);
            pages(&stream, file, 0);
        }
    }
    pages(&stream, file, 1);
}

static void opus(FILE *file, const float *tone)
{
    unsigned char data[4000], head[19] = "OpusHead\1\1", tags[16] = "OpusTags";
    int error;
    ogg_stream_state stream;
    ogg_packet packet = {head, sizeof(head), 1, 0, 0, 0};
    OpusEncoder *encoder = opus_encoder_create(48000, 1, OPUS_APPLICATION_AUDIO, &error);
    check(!error && !ogg_stream_init(&stream, 1));
    head[12] = 0x80;
    head[13] = 0xbb;
    ogg_stream_packetin(&stream, &packet);
    pages(&stream, file, 1);
    packet = (ogg_packet){tags, sizeof(tags), 0, 0, 0, 1};
    ogg_stream_packetin(&stream, &packet);
    pages(&stream, file, 1);
    for (int i = 0; i < FRAMES; i += 960) {
        int size = opus_encode_float(encoder, tone + i, 960, data, sizeof(data));
        check(size > 0);
        packet = (ogg_packet){data, size, 0, i + 960 == FRAMES, i + 960, i / 960 + 2};
        ogg_stream_packetin(&stream, &packet);
        pages(&stream, file, 0);
    }
    pages(&stream, file, 1);
}

static void flac(FILE *file, const float *tone)
{
    static FLAC__int32 samples[FRAMES];
    FLAC__StreamEncoder *encoder = FLAC__stream_encoder_new();
    for (int i = 0; i < FRAMES; ++i)
        samples[i] = lrintf(tone[i] * 32767);
    check(encoder && FLAC__stream_encoder_set_channels(encoder, 1) &&
        FLAC__stream_encoder_set_bits_per_sample(encoder, 16) &&
        FLAC__stream_encoder_set_sample_rate(encoder, 48000));
    check(!FLAC__stream_encoder_init_FILE(encoder, file, NULL, NULL));
    check(FLAC__stream_encoder_process_interleaved(encoder, samples, FRAMES) && FLAC__stream_encoder_finish(encoder));
}

int main(int argc, char **argv)
{
    static float tone[FRAMES];
    check(argc == 4);
    FILE *file = fopen(argv[3], "wb");
    check(file != NULL);
    for (int i = 0; i < FRAMES; ++i)
        tone[i] = 0.5 * sin(2 * 3.14159265358979 * atof(argv[2]) * i / 48000);
    if (!strcmp(argv[1], "flac")) {
        flac(file, tone);
        return 0;
    }
    (strcmp(argv[1], "opus") ? vorbis : opus)(file, tone);
    return fclose(file) != 0;
}
