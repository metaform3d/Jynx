#include <stdlib.h>
#include "CJynxAudio.h"
#define STB_VORBIS_HEADER_ONLY
#define STB_VORBIS_NO_STDIO
#include "stb_vorbis.c"

int jynx_decode_vorbis(const unsigned char *data, int length, int *channels, int *sample_rate, float **output) {
    int error = 0;
    stb_vorbis *vorbis = stb_vorbis_open_memory(data, length, &error, NULL);
    if (!vorbis) return -1;
    stb_vorbis_info info = stb_vorbis_get_info(vorbis);
    int count = info.channels;
    // The stream's length is a hint (it can be missing or short): grow if more arrives.
    int capacity = (int)stb_vorbis_stream_length_in_samples(vorbis);
    if (capacity <= 0) capacity = 1 << 16;
    float *buffer = malloc((size_t)capacity * count * sizeof(float));
    int frames = 0;
    while (buffer) {
        if (frames == capacity) {
            capacity *= 2;
            float *grown = realloc(buffer, (size_t)capacity * count * sizeof(float));
            if (!grown) { free(buffer); buffer = NULL; break; }
            buffer = grown;
        }
        int got = stb_vorbis_get_samples_float_interleaved(vorbis, count, buffer + (size_t)frames * count,
                                                          (capacity - frames) * count);
        if (got == 0) break;
        frames += got;
    }
    stb_vorbis_close(vorbis);
    if (!buffer) return -1;
    *channels = count;
    *sample_rate = (int)info.sample_rate;
    *output = buffer;
    return frames;
}

void jynx_audio_free(void *pointer) { free(pointer); }
