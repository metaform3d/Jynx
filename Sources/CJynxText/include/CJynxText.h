// C pieces for Jynx's text: stb_truetype (public domain, v1.28) and the built-in font.
#ifndef CJYNXTEXT_H
#define CJYNXTEXT_H
#include <stddef.h>  // stb_truetype.h uses size_t in its declarations
#include "stb_truetype.h"

/// Noto Sans Regular, subset (see default_font.c and OFL.txt).
extern const unsigned char jynx_default_font[];
extern const unsigned int jynx_default_font_size;

/// The built-in font's bytes, for Swift (which can't import arrays of unknown size).
static inline const unsigned char *jynx_default_font_data(void) { return jynx_default_font; }
#endif
