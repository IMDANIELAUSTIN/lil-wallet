//
//  SaltDAADecoder.m
//  Salt
//
//  Ported and hardened from DolbyLaboratories/DAAPlay (DAADecoder.m) with
//  SALT_HAS_DOLBY_DAA_SDK drop-in compilation gating.
//

#import "SaltDAADecoder.h"
#import <TargetConditionals.h>

#ifndef SALT_HAS_DOLBY_DAA_SDK
#define SALT_HAS_DOLBY_DAA_SDK 0
#endif

#if SALT_HAS_DOLBY_DAA_SDK && !TARGET_OS_SIMULATOR
#import "dlb_decode_api.h"
#define SALT_DAA_ACTIVE 1
#else
#define SALT_DAA_ACTIVE 0
#endif

#define SALT_DAA_SAMPLE_RATE           (48000)
#define SALT_DAA_AC4_SAMPLES_PER_FRAME (2048)
#define SALT_DAA_AC4_SAMPLES_PER_BLOCK (256)
#define SALT_DAA_ESTIMATED_LATENCY     (3168)

@implementation SaltDAADecodedBlock
@end

@interface SaltDAADecoder ()
#if SALT_DAA_ACTIVE
@property (nonatomic, assign) dlb_buffer outputDlbBuffer;
@property (nonatomic, assign) void *decoder;
@property (nonatomic, assign) size_t maxOutputBufferSize;
@property (nonatomic, assign) float *pcmOutputBuffer;
#endif
@property (nonatomic, copy, readwrite) NSString *daaVersion;
@property (nonatomic, copy, readwrite) NSString *daaAPIVersion;
@property (nonatomic, copy, readwrite) NSString *coreDecoderVersion;
@property (nonatomic, assign, readwrite) long long timeInSamples;
@property (nonatomic, assign, readwrite) long long latencyInSamples;
@property (nonatomic, assign, readwrite) long long startUpSamples;
@property (nonatomic, assign) int packetCounter;
@property (nonatomic, assign) int numSamplesBuffered;
@property (nonatomic, strong, nullable) AVAudioFormat *interleavedFormat;
@property (nonatomic, strong, nullable) AVAudioPCMBuffer *audioOutputBuffer;
@end

@implementation SaltDAADecoder

+ (BOOL)isSDKIntegrated {
#if SALT_DAA_ACTIVE
    return YES;
#else
    return NO;
#endif
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _daaVersion = SALT_DAA_ACTIVE ? @"3.5.7" : @"Not Installed";
        _daaAPIVersion = SALT_DAA_ACTIVE ? @"DAA API" : @"Standby (Drop-In Ready)";
        _coreDecoderVersion = SALT_DAA_ACTIVE ? @"AC-4 Core" : @"Pending Licensed SDK";
        _latencyInSamples = SALT_DAA_ESTIMATED_LATENCY;
        _startUpSamples = SALT_DAA_ESTIMATED_LATENCY;
    }
    return self;
}

- (void)dealloc {
    [self end];
}

- (BOOL)createDecoderFor:(SaltDAADecoderInputType)type
             isHeadphone:(BOOL)isHeadphone
           isVirtualized:(BOOL)isVirtualized {
#if SALT_DAA_ACTIVE
    [self end];

    dlb_decode_query_ip queryIp;
    dlb_decode_query_info_op queryOp;
    dlb_decode_query_mem_op queryMemOp;
    memset(&queryIp, 0, sizeof(queryIp));
    memset(&queryOp, 0, sizeof(queryOp));
    memset(&queryMemOp, 0, sizeof(queryMemOp));

    switch (type) {
        case SaltDAADecoderInputTypeAC4Simple:
            queryIp.input_bitstream_format = DLB_DECODE_INPUT_FORMAT_AC4;
            queryIp.input_bitstream_type = DLB_DECODE_INPUT_TYPE_AC4_SIMPLE_TRANSPORT;
            break;
        case SaltDAADecoderInputTypeAC4Raw:
            queryIp.input_bitstream_format = DLB_DECODE_INPUT_FORMAT_AC4;
            queryIp.input_bitstream_type = DLB_DECODE_INPUT_TYPE_AC4_RAW_FRAME;
            break;
        case SaltDAADecoderInputTypeDDP:
            queryIp.input_bitstream_format = DLB_DECODE_INPUT_FORMAT_DDP;
            queryIp.input_bitstream_type = DLB_DECODE_INPUT_TYPE_UNDEFINED;
            break;
    }

    queryIp.output_datatype = DLB_BUFFER_FLOAT;
    queryIp.timescale = SALT_DAA_SAMPLE_RATE;

    if (dlb_decode_query_info(&queryIp, &queryOp) != DLB_DECODE_ERR_NO_ERROR) {
        NSLog(@"[SaltDAADecoder] dlb_decode_query_info failed");
        return NO;
    }

    self.daaVersion = [NSString stringWithUTF8String:queryOp.daa_version] ?: @"3.5.7";
    self.daaAPIVersion = [NSString stringWithUTF8String:queryOp.daa_api_version] ?: @"DAA API";
    self.coreDecoderVersion = [NSString stringWithUTF8String:queryOp.core_decoder_version] ?: @"AC-4";

    if (dlb_decode_query_memory(&queryIp, &queryMemOp) != DLB_DECODE_ERR_NO_ERROR) {
        NSLog(@"[SaltDAADecoder] dlb_decode_query_memory failed");
        return NO;
    }

    void *decoderMemory = calloc(1, queryMemOp.decoder_size);
    if (!decoderMemory) {
        return NO;
    }
    _decoder = decoderMemory;

    if (dlb_decode_open(&queryIp, _decoder) != DLB_DECODE_ERR_NO_ERROR) {
        NSLog(@"[SaltDAADecoder] dlb_decode_open failed");
        [self end];
        return NO;
    }

    _outputDlbBuffer.ppdata = (void **)calloc(1, sizeof(void *) * DLB_DECODE_PCMOUT_CHANNELS);
    if (!_outputDlbBuffer.ppdata) {
        [self end];
        return NO;
    }

    _maxOutputBufferSize = queryMemOp.output_buffer_size;
    _pcmOutputBuffer = (float *)calloc(_maxOutputBufferSize, sizeof(float));
    if (!_pcmOutputBuffer) {
        [self end];
        return NO;
    }

    self.interleavedFormat = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32
                                                              sampleRate:SALT_DAA_SAMPLE_RATE
                                                                channels:DLB_DECODE_PCMOUT_CHANNELS
                                                             interleaved:YES];
    self.audioOutputBuffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:self.interleavedFormat
                                                           frameCapacity:SALT_DAA_AC4_SAMPLES_PER_BLOCK];

    [self setHeadphoneEndpoint:isHeadphone];
    [self setVirtualizerEnabled:isVirtualized];
    [self setDialogEnhancementDB:0];
    [self setOutputReferenceLevelLKFS:-16];

    int paramVal = DLB_DECODE_PRESENTATION_DEFAULT;
    dlb_decode_setparam(_decoder, DLB_DECODE_CTL_PRESENTATION_ID, &paramVal, sizeof(paramVal));

    paramVal = DLB_DECODE_MAIN_ASSO_PREF_DEFAULT;
    dlb_decode_setparam(_decoder, DLB_DECODE_CTL_MAIN_ASSO_PREF_ID, &paramVal, sizeof(paramVal));

    self.timeInSamples = 0;
    self.latencyInSamples = SALT_DAA_ESTIMATED_LATENCY;
    self.startUpSamples = SALT_DAA_ESTIMATED_LATENCY;
    self.packetCounter = 0;
    self.numSamplesBuffered = 0;
    return YES;
#else
    (void)type;
    (void)isHeadphone;
    (void)isVirtualized;
    return NO;
#endif
}

- (void)setHeadphoneEndpoint:(BOOL)isHeadphone {
#if SALT_DAA_ACTIVE
    if (!_decoder) return;
    dlb_decode_endpoint value = isHeadphone ? DLB_DECODE_ENDP_STEREO_HEADPHONE : DLB_DECODE_ENDP_STEREO_SPEAKER;
    dlb_decode_setparam(_decoder, DLB_DECODE_CTL_ENDPOINT_ID, &value, sizeof(value));
#else
    (void)isHeadphone;
#endif
}

- (void)setVirtualizerEnabled:(BOOL)enable {
#if SALT_DAA_ACTIVE
    if (!_decoder) return;
    dlb_decode_virtualizer_onoff value = enable ? DLB_DECODE_VIRTUALIZER_ON : DLB_DECODE_VIRTUALIZER_OFF;
    dlb_decode_setparam(_decoder, DLB_DECODE_CTL_VIRTUALIZER_ID, &value, sizeof(value));
#else
    (void)enable;
#endif
}

- (void)setDialogEnhancementDB:(int)gainDB {
#if SALT_DAA_ACTIVE
    if (!_decoder) return;
    int clamped = MAX(0, MIN(gainDB, 12));
    dlb_decode_setparam(_decoder, DLB_DECODE_CTL_DIALOG_ENHANCEMENT_ID, &clamped, sizeof(clamped));
#else
    (void)gainDB;
#endif
}

- (void)setOutputReferenceLevelLKFS:(int)orl {
#if SALT_DAA_ACTIVE
    if (!_decoder) return;
    int clamped = MAX(-31, MIN(orl, -11));
    dlb_decode_setparam(_decoder, DLB_DECODE_CTL_OUTPUT_REFERENCE_LEVEL_ID, &clamped, sizeof(clamped));
#else
    (void)orl;
#endif
}

- (BOOL)isReadyToDecode {
    return self.numSamplesBuffered == 0;
}

- (BOOL)decodeFrameData:(NSData *)data timestamp:(NSInteger)timestamp {
#if SALT_DAA_ACTIVE
    (void)timestamp;
    if (!_decoder || self.numSamplesBuffered != 0) {
        return NO;
    }

    unsigned int bytesConsumed = 0;
    int timesliceCompleted = 0;
    dlb_decode_io_params ioParams = {0};

    memset(_pcmOutputBuffer, 0, _maxOutputBufferSize * sizeof(float));
    _outputDlbBuffer.ppdata[0] = &_pcmOutputBuffer[0];
    _outputDlbBuffer.ppdata[1] = &_pcmOutputBuffer[1];
    ioParams.pcm_output_buf = &_outputDlbBuffer;

    int err = dlb_decode_addbytes(_decoder,
                                  data.bytes,
                                  (unsigned int)data.length,
                                  self.timeInSamples,
                                  &bytesConsumed,
                                  &timesliceCompleted);
    if (err != DLB_DECODE_ERR_NO_ERROR || !timesliceCompleted) {
        return NO;
    }

    err = dlb_decode_process(_decoder, &ioParams);
    if (err != DLB_DECODE_ERR_NO_ERROR || ioParams.output_samples_num != SALT_DAA_AC4_SAMPLES_PER_FRAME) {
        return NO;
    }

    self.latencyInSamples = self.timeInSamples - ioParams.output_timestamp;
    self.timeInSamples += (long long)data.length;
    self.numSamplesBuffered += ioParams.output_samples_num;
    return YES;
#else
    (void)data;
    (void)timestamp;
    return NO;
#endif
}

- (nullable SaltDAADecodedBlock *)nextBlock {
#if SALT_DAA_ACTIVE
    if (self.numSamplesBuffered == 0 || !self.audioOutputBuffer) {
        return nil;
    }

    int offsetToCurrentBlock = SALT_DAA_AC4_SAMPLES_PER_FRAME - self.numSamplesBuffered;
    const size_t ch = DLB_DECODE_PCMOUT_CHANNELS;
    uint8_t *baseBytes = (uint8_t *)_outputDlbBuffer.ppdata[0];

    if (self.startUpSamples > 0) {
        long long samplesToCopy = SALT_DAA_AC4_SAMPLES_PER_BLOCK - self.startUpSamples;
        if (samplesToCopy <= 0) {
            self.audioOutputBuffer.frameLength = 0;
            self.startUpSamples -= SALT_DAA_AC4_SAMPLES_PER_BLOCK;
        } else {
            self.audioOutputBuffer.frameLength = (AVAudioFrameCount)samplesToCopy;
            memcpy(self.audioOutputBuffer.audioBufferList->mBuffers[0].mData,
                   baseBytes + ((size_t)(self.startUpSamples + offsetToCurrentBlock) * ch * sizeof(float)),
                   (size_t)samplesToCopy * ch * sizeof(float));
            self.startUpSamples = 0;
        }
    } else {
        self.audioOutputBuffer.frameLength = SALT_DAA_AC4_SAMPLES_PER_BLOCK;
        memcpy(self.audioOutputBuffer.audioBufferList->mBuffers[0].mData,
               baseBytes + ((size_t)offsetToCurrentBlock * ch * sizeof(float)),
               SALT_DAA_AC4_SAMPLES_PER_BLOCK * ch * sizeof(float));
    }

    self.numSamplesBuffered -= SALT_DAA_AC4_SAMPLES_PER_BLOCK;

    SaltDAADecodedBlock *block = [[SaltDAADecodedBlock alloc] init];
    block.buffer = self.audioOutputBuffer;
    block.packetNumber = ++self.packetCounter;
    return block;
#else
    return nil;
#endif
}

- (void)end {
#if SALT_DAA_ACTIVE
    if (_pcmOutputBuffer != NULL) {
        free(_pcmOutputBuffer);
        _pcmOutputBuffer = NULL;
    }
    if (_outputDlbBuffer.ppdata != NULL) {
        free(_outputDlbBuffer.ppdata);
        _outputDlbBuffer.ppdata = NULL;
    }
    if (_decoder != NULL) {
        dlb_decode_close(_decoder);
        free(_decoder);
        _decoder = NULL;
    }
#endif
    self.numSamplesBuffered = 0;
}

@end
