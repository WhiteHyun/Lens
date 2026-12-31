#pragma once

#include <brotli/decode.h>

BrotliDecoderState *LensBrotliDecoderCreate(void);
void LensBrotliDecoderDestroy(BrotliDecoderState *state);
