//
//  SaltAVMBridge.h
//  Salt
//
//  Opt-in native C bridge for AOMedia AVM (AV2 v1.0.0) reference library.
//  Disabled by default (SALT_HAS_AVM_CODEC == 0); enabled via Scripts/build-avm-ios.sh --enable.
//

#ifndef SALT_AVM_BRIDGE_H
#define SALT_AVM_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

bool salt_avm_is_compiled(void);
const char *salt_avm_version_string(void);

typedef struct SaltAVMDecoderContext SaltAVMDecoderContext;

SaltAVMDecoderContext *salt_avm_decoder_create(int threads);
int salt_avm_decoder_decode(SaltAVMDecoderContext *ctx, const uint8_t *data, size_t size);
void salt_avm_decoder_destroy(SaltAVMDecoderContext *ctx);

#ifdef __cplusplus
}
#endif

#endif // SALT_AVM_BRIDGE_H
