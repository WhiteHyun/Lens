#include "BrotliStreamingSupport.h"
#include <stdlib.h>

// SwiftBrotli is pinned to 0.1.0. Its CBrotli public include directory is
// exported by SwiftPM; this sibling header is from that exact same source.
// Allocate the real struct, never a guessed-size opaque buffer.
// The package also hides these helpers when combining its C objects. Compile
// local copies from the pinned dependency with internal linkage, keeping the
// state layout and allocation routines in sync with its public stream decoder.
#define BROTLI_INTERNAL static
#include <../dec/bit_reader.c>
#include <../dec/state.c>

BrotliDecoderState *LensBrotliDecoderCreate(void) {
    BrotliDecoderState *state = malloc(sizeof(*state));
    if (state == NULL) return NULL;
    if (!BrotliDecoderStateInit(state, NULL, NULL, NULL)) {
        free(state);
        return NULL;
    }
    return state;
}

void LensBrotliDecoderDestroy(BrotliDecoderState *state) {
    if (state == NULL) return;
    BrotliDecoderStateCleanup(state);
    free(state);
}
