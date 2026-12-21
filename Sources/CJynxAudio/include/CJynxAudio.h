// C pieces for Jynx's audio: Ogg Vorbis decoding with stb_vorbis (public domain / MIT, v1.25),
// from memory (Jynx reads the files itself). Native builds only: browsers decode audio themselves.
#ifndef CJYNXAUDIO_H
#define CJYNXAUDIO_H

/// Decodes a whole Ogg Vorbis file into interleaved 32-bit float samples. Returns the number
/// of frames (samples per channel), or -1 if the data isn't Ogg Vorbis. On success `*output`
/// holds `frames * channels` floats: free it with `jynx_audio_free`.
int jynx_decode_vorbis(const unsigned char *data, int length, int *channels, int *sample_rate, float **output);

void jynx_audio_free(void *pointer);

#endif
