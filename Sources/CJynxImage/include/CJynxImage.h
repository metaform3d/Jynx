// C pieces for Jynx's images: stb_image (public domain / MIT, v2.34), PNG and JPEG only,
// decoding from memory (Jynx reads the files itself, natively and in the browser).
#ifndef CJYNXIMAGE_H
#define CJYNXIMAGE_H
#define STBI_NO_STDIO
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_NO_LINEAR
#define STBI_NO_HDR
#include "stb_image.h"
#endif
