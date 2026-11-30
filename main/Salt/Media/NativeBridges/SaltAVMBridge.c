//
//  SaltAVMBridge.c
//  Salt
//
//  Conditional AOMedia AVM (AV2 v1.0.0) bridge implementation.
//

#include "SaltAVMBridge.h"
#include <stdlib.h>
#include <string.h>

#ifndef SALT_HAS_AVM_CODEC
#define SALT_HAS_AVM_CODEC 0
#endif

#if SALT_HAS_AVM_CODEC
#include <aom/aom_decoder.h>
#include <aom/aomdx.h>
#endif

struct SaltAVMDecoderContext {
#if SALT_HAS_AVM_CODEC
    aom_codec_ctx_t codec;
    bool initialized;
#else
    int placeholder;
#endif
};

bool salt_avm_is_compiled(void) {
#if SALT_HAS_AVM_CODEC
    return true;
#else
    return false;
#endif
}

const char *salt_avm_version_string(void) {
#if SALT_HAS_AVM_CODEC
    return aom_codec_version_str();
#else
    return "Standby (Pluggable AV2 Adapter — run Scripts/build-avm-ios.sh --enable)";
#endif
}

SaltAVMDecoderContext *salt_avm_decoder_create(int threads) {
#if SALT_HAS_AVM_CODEC
    SaltAVMDecoderContext *ctx = (SaltAVMDecoderContext *)calloc(1, sizeof(SaltAVMDecoderContext));
    if (!ctx) return NULL;
    aom_codec_dec_cfg_t cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.threads = (unsigned int)(threads > 0 ? threads : 4);
    if (aom_codec_dec_init(&ctx->codec, aom_codec_av1_dx(), &cfg, 0) != AOM_CODEC_OK) {
        free(ctx);
        return NULL;
    }
    ctx->initialized = true;
    return ctx;
#else
    (void)threads;
    return NULL;
#endif
}

int salt_avm_decoder_decode(SaltAVMDecoderContext *ctx, const uint8_t *data, size_t size) {
#if SALT_HAS_AVM_CODEC
    if (!ctx || !ctx->initialized || !data || size == 0) return -1;
    aom_codec_err_t err = aom_codec_decode(&ctx->codec, data, size, NULL);
    return err == AOM_CODEC_OK ? 0 : (int)err;
#else
    (void)ctx;
    (void)data;
    (void)size;
    return -1;
#endif
}

void salt_avm_decoder_destroy(SaltAVMDecoderContext *ctx) {
    if (!ctx) return;
#if SALT_HAS_AVM_CODEC
    if (ctx->initialized) {
        aom_codec_destroy(&ctx->codec);
        ctx->initialized = false;
    }
#endif
    free(ctx);
}
