//
//  SaltFFmpegDemuxDecoder.m
//  SaltMediaCore
//
//  Direct libavformat + libavcodec + libswresample + VideoToolbox real-time
//  demux & decode bridge for Salt's hybrid playback engine.
//

#import "SaltFFmpegDemuxDecoder.h"
#import <VideoToolbox/VideoToolbox.h>

static NSErrorDomain const SaltFFmpegErrorDomain = @"com.astndsgn.salt.ffmpeg";

@implementation SaltFFmpegTrackSummary
@end

@implementation SaltFFmpegChapterSummary
@end

@implementation SaltFFmpegMediaSummary
@end

@implementation SaltFFmpegDecodedOutput

- (void)setPixelBuffer:(CVPixelBufferRef)pixelBuffer {
    if (_pixelBuffer == pixelBuffer) {
        return;
    }
    if (_pixelBuffer != NULL) {
        CVPixelBufferRelease(_pixelBuffer);
    }
    _pixelBuffer = pixelBuffer != NULL ? CVPixelBufferRetain(pixelBuffer) : NULL;
}

- (void)dealloc {
    if (_pixelBuffer != NULL) {
        CVPixelBufferRelease(_pixelBuffer);
        _pixelBuffer = NULL;
    }
}

@end

@implementation SaltFFmpegTranscodeStatistics
@end

#if SALT_FFMPEG_ENABLED

#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/avutil.h>
#include <libavutil/channel_layout.h>
#include <libavutil/dict.h>
#include <libavutil/dovi_meta.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_videotoolbox.h>
#include <libavutil/imgutils.h>
#include <libavutil/mastering_display_metadata.h>
#include <libavutil/opt.h>
#include <libavutil/pixdesc.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>

#import <ffmpegkit/FFmpegKit.h>
#import <ffmpegkit/FFmpegKitConfig.h>
#import <ffmpegkit/FFprobeKit.h>
#import <ffmpegkit/ReturnCode.h>

static NSString *SaltFFmpegErrorString(int errnum) {
    char buf[256] = {0};
    av_strerror(errnum, buf, sizeof(buf));
    return [NSString stringWithUTF8String:buf] ?: @"Unknown FFmpeg error";
}

static NSString *SaltFourCCString(uint32_t tag) {
    char chars[5];
    chars[0] = (char)(tag & 0xFF);
    chars[1] = (char)((tag >> 8) & 0xFF);
    chars[2] = (char)((tag >> 16) & 0xFF);
    chars[3] = (char)((tag >> 24) & 0xFF);
    chars[4] = '\0';
    for (int i = 0; i < 4; i++) {
        if (chars[i] < 32 || chars[i] > 126) {
            return @"";
        }
    }
    return [NSString stringWithUTF8String:chars] ?: @"";
}

static enum AVPixelFormat SaltSelectVideoToolboxFormat(AVCodecContext *ctx, const enum AVPixelFormat *pix_fmts) {
    for (const enum AVPixelFormat *p = pix_fmts; *p != AV_PIX_FMT_NONE; p++) {
        if (*p == AV_PIX_FMT_VIDEOTOOLBOX) {
            return *p;
        }
    }
    return pix_fmts[0];
}

static BOOL SaltSupportsVideoToolboxHardwareForCodec(enum AVCodecID codecID) {
    switch (codecID) {
        case AV_CODEC_ID_H264:
            return VTIsHardwareDecodeSupported(kCMVideoCodecType_H264);
        case AV_CODEC_ID_HEVC:
            return VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC);
        case AV_CODEC_ID_VP9:
            return VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9);
        case AV_CODEC_ID_AV1:
            return VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1);
        case AV_CODEC_ID_PRORES:
            return YES;
        default:
            return NO;
    }
}

static NSString *SaltStripASSFormatting(NSString *raw) {
    if (!raw || raw.length == 0) {
        return @"";
    }
    // ASS Dialogue lines have 8-9 comma-separated header fields before text payload
    NSString *working = raw;
    if ([working hasPrefix:@"Dialogue:"]) {
        NSArray<NSString *> *parts = [working componentsSeparatedByString:@","];
        if (parts.count > 9) {
            NSArray<NSString *> *textParts = [parts subarrayWithRange:NSMakeRange(9, parts.count - 9)];
            working = [textParts componentsJoinedByString:@","];
        }
    }
    // Remove {\...} ASS override blocks
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"\\{[^\\}]*\\}" options:0 error:nil];
    if (regex) {
        working = [regex stringByReplacingMatchesInString:working options:0 range:NSMakeRange(0, working.length) withTemplate:@""];
    }
    working = [working stringByReplacingOccurrencesOfString:@"\\N" withString:@"\n"];
    working = [working stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
    working = [working stringByReplacingOccurrencesOfString:@"\\h" withString:@" "];
    return [working stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// MARK: - Demux / Decoder Implementation

@interface SaltFFmpegDemuxDecoder () {
    AVFormatContext *_formatCtx;
    AVCodecContext *_videoCtx;
    AVCodecContext *_audioCtx;
    AVCodecContext *_subtitleCtx;
    AVBufferRef *_hwDeviceCtx;
    struct SwrContext *_swrCtx;
    struct SwsContext *_swsCtx;
    CVPixelBufferPoolRef _pixelBufferPool;
    int _poolWidth;
    int _poolHeight;
    OSType _poolPixelFormat;

    AVPacket *_packet;
    AVFrame *_videoFrame;
    AVFrame *_audioFrame;

    int _videoStreamIndex;
    int _audioStreamIndex;
    int _subtitleStreamIndex;
    BOOL _videoExternalCodec;
    BOOL _audioPassthroughAC4;
    BOOL _audioPassthroughEAC3;
    BOOL _preferHardware;
    BOOL _enableEAC3Passthrough;
    BOOL _isUsingHardwareVideoDecode;
    NSString *_activeVideoDecoderName;

    // Buffered decoded outputs when a single packet yields multiple frames
    NSMutableArray<SaltFFmpegDecodedOutput *> *_pendingOutputs;
}
@property (nonatomic, strong, readwrite, nullable) SaltFFmpegMediaSummary *summary;
@property (nonatomic, assign, readwrite) BOOL isOpen;
@end

@implementation SaltFFmpegDemuxDecoder

+ (void)registerSupplementalHardwareDecoders {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (@available(iOS 26.2, *)) {
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9);
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1);
        }
    });
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _videoStreamIndex = -1;
        _audioStreamIndex = -1;
        _subtitleStreamIndex = -1;
        _pendingOutputs = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    [self close];
}

- (BOOL)enableEAC3Passthrough {
    return _enableEAC3Passthrough;
}

- (BOOL)openWithURLString:(NSString *)urlString
     preferHardwareDecode:(BOOL)preferHardware
    enableEAC3Passthrough:(BOOL)enableEAC3Passthrough
                    error:(NSError * _Nullable * _Nullable)error {
    [self close];
    [[self class] registerSupplementalHardwareDecoders];

    _preferHardware = preferHardware;
    _enableEAC3Passthrough = enableEAC3Passthrough;

    avformat_network_init();

    AVDictionary *options = NULL;
    av_dict_set(&options, "reconnect", "1", 0);
    av_dict_set(&options, "reconnect_streamed", "1", 0);
    av_dict_set(&options, "reconnect_delay_max", "4", 0);
    av_dict_set(&options, "rw_timeout", "15000000", 0);

    int ret = avformat_open_input(&_formatCtx, urlString.UTF8String, NULL, &options);
    av_dict_free(&options);

    if (ret < 0 || !_formatCtx) {
        if (error) {
            *error = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                         code:ret
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to open media: %@", SaltFFmpegErrorString(ret)]}];
        }
        [self close];
        return NO;
    }

    ret = avformat_find_stream_info(_formatCtx, NULL);
    if (ret < 0) {
        if (error) {
            *error = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                         code:ret
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to read stream info: %@", SaltFFmpegErrorString(ret)]}];
        }
        [self close];
        return NO;
    }

    _videoStreamIndex = av_find_best_stream(_formatCtx, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
    _audioStreamIndex = av_find_best_stream(_formatCtx, AVMEDIA_TYPE_AUDIO, -1, _videoStreamIndex, NULL, 0);
    _subtitleStreamIndex = av_find_best_stream(_formatCtx, AVMEDIA_TYPE_SUBTITLE, -1, _videoStreamIndex, NULL, 0);

    if (_videoStreamIndex >= 0) {
        if (![self openVideoDecoderForStreamIndex:_videoStreamIndex error:error]) {
            [self close];
            return NO;
        }
    }

    if (_audioStreamIndex >= 0) {
        if (![self openAudioDecoderForStreamIndex:_audioStreamIndex error:error]) {
            // Non-fatal: continue with video even if audio track needs external decoder
            NSLog(@"[SaltFFmpegDemuxDecoder] Audio decoder open warning: %@", error ? *error : @"");
        }
    }

    if (_subtitleStreamIndex >= 0) {
        [self openSubtitleDecoderForStreamIndex:_subtitleStreamIndex];
    }

    _packet = av_packet_alloc();
    _videoFrame = av_frame_alloc();
    _audioFrame = av_frame_alloc();

    self.summary = [self buildMediaSummary];
    self.isOpen = YES;
    return YES;
}

- (BOOL)openVideoDecoderForStreamIndex:(int)streamIndex error:(NSError **)error {
    if (_videoCtx) {
        avcodec_free_context(&_videoCtx);
    }
    if (_hwDeviceCtx) {
        av_buffer_unref(&_hwDeviceCtx);
    }
    _isUsingHardwareVideoDecode = NO;
    _videoExternalCodec = NO;
    _activeVideoDecoderName = @"None";

    AVStream *stream = _formatCtx->streams[streamIndex];
    AVCodecParameters *par = stream->codecpar;
    NSString *tagStr = SaltFourCCString(par->codec_tag).lowercaseString;

    // Recognize AV2 (av02) and hand off to ExternalVideoCodecAdapter (AVM if enabled)
    if ([tagStr isEqualToString:@"av02"] || [tagStr isEqualToString:@"av2 "]) {
        _videoExternalCodec = YES;
        _activeVideoDecoderName = @"External AV2 Adapter";
        return YES;
    }

    const AVCodec *codec = NULL;
    BOOL useHW = _preferHardware && SaltSupportsVideoToolboxHardwareForCodec(par->codec_id);

    if (par->codec_id == AV_CODEC_ID_AV1 && !useHW) {
        // Prefer high-speed ARM64 NEON dav1d when VideoToolbox hardware AV1 is unavailable
        codec = avcodec_find_decoder_by_name("libdav1d");
    }
    if (!codec) {
        codec = avcodec_find_decoder(par->codec_id);
    }
    if (!codec) {
        if (error) {
            *error = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                         code:-2
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"No decoder available for video codec (%s / %@)", avcodec_get_name(par->codec_id), tagStr]}];
        }
        return NO;
    }

    _videoCtx = avcodec_alloc_context3(codec);
    if (!_videoCtx) {
        return NO;
    }
    int ret = avcodec_parameters_to_context(_videoCtx, par);
    if (ret < 0) {
        return NO;
    }

    NSUInteger cpuCount = NSProcessInfo.processInfo.processorCount;
    _videoCtx->thread_count = (int)MAX(2, MIN(cpuCount, 8));
    _videoCtx->thread_type = FF_THREAD_FRAME | FF_THREAD_SLICE;

    if (useHW) {
        int hwRet = av_hwdevice_ctx_create(&_hwDeviceCtx, AV_HWDEVICE_TYPE_VIDEOTOOLBOX, NULL, NULL, 0);
        if (hwRet >= 0 && _hwDeviceCtx) {
            _videoCtx->hw_device_ctx = av_buffer_ref(_hwDeviceCtx);
            _videoCtx->get_format = SaltSelectVideoToolboxFormat;
            _isUsingHardwareVideoDecode = YES;
        }
    }

    ret = avcodec_open2(_videoCtx, codec, NULL);
    if (ret < 0 && _isUsingHardwareVideoDecode) {
        // Transparently retry in software NEON mode if VideoToolbox refuses profile/level
        avcodec_free_context(&_videoCtx);
        av_buffer_unref(&_hwDeviceCtx);
        _isUsingHardwareVideoDecode = NO;

        if (par->codec_id == AV_CODEC_ID_AV1) {
            const AVCodec *dav1d = avcodec_find_decoder_by_name("libdav1d");
            if (dav1d) {
                codec = dav1d;
            }
        }
        _videoCtx = avcodec_alloc_context3(codec);
        avcodec_parameters_to_context(_videoCtx, par);
        _videoCtx->thread_count = (int)MAX(2, MIN(cpuCount, 8));
        _videoCtx->thread_type = FF_THREAD_FRAME | FF_THREAD_SLICE;
        ret = avcodec_open2(_videoCtx, codec, NULL);
    }

    if (ret < 0) {
        if (error) {
            *error = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                         code:ret
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to open video decoder %s: %@", codec->name, SaltFFmpegErrorString(ret)]}];
        }
        return NO;
    }

    if (_isUsingHardwareVideoDecode) {
        _activeVideoDecoderName = [NSString stringWithFormat:@"%s (VideoToolbox HW)", codec->name];
    } else {
        _activeVideoDecoderName = [NSString stringWithFormat:@"%s (ARM64 NEON)", codec->name];
    }
    return YES;
}

- (BOOL)openAudioDecoderForStreamIndex:(int)streamIndex error:(NSError **)error {
    if (_audioCtx) {
        avcodec_free_context(&_audioCtx);
    }
    if (_swrCtx) {
        swr_free(&_swrCtx);
    }
    _audioPassthroughAC4 = NO;
    _audioPassthroughEAC3 = NO;

    AVStream *stream = _formatCtx->streams[streamIndex];
    AVCodecParameters *par = stream->codecpar;
    NSString *tagStr = SaltFourCCString(par->codec_tag).lowercaseString;

    // AC-4 streams are delivered as raw frames directly to DolbyAC4AudioEngine (DAAPlay)
    if (par->codec_id == AV_CODEC_ID_AC4 || [tagStr isEqualToString:@"ac-4"]) {
        _audioPassthroughAC4 = YES;
        return YES;
    }

    // E-AC-3 (including Dolby Digital Plus JOC / Atmos) can pass compressed to AVSampleBufferAudioRenderer
    if (_enableEAC3Passthrough && par->codec_id == AV_CODEC_ID_EAC3) {
        _audioPassthroughEAC3 = YES;
        return YES;
    }

    const AVCodec *codec = avcodec_find_decoder(par->codec_id);
    if (!codec) {
        if (error) {
            *error = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                         code:-3
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"No audio decoder for %s", avcodec_get_name(par->codec_id)]}];
        }
        return NO;
    }

    _audioCtx = avcodec_alloc_context3(codec);
    if (!_audioCtx) {
        return NO;
    }
    if (avcodec_parameters_to_context(_audioCtx, par) < 0) {
        return NO;
    }
    int ret = avcodec_open2(_audioCtx, codec, NULL);
    if (ret < 0) {
        if (error) {
            *error = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                         code:ret
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to open audio decoder: %@", SaltFFmpegErrorString(ret)]}];
        }
        return NO;
    }

    AVChannelLayout outLayout;
    int outChannels = _audioCtx->ch_layout.nb_channels > 0 ? MIN(_audioCtx->ch_layout.nb_channels, 8) : 2;
    av_channel_layout_default(&outLayout, outChannels);

    AVChannelLayout inLayout;
    if (_audioCtx->ch_layout.nb_channels > 0) {
        av_channel_layout_copy(&inLayout, &_audioCtx->ch_layout);
    } else {
        av_channel_layout_default(&inLayout, 2);
    }

    int outSampleRate = _audioCtx->sample_rate > 0 ? _audioCtx->sample_rate : 48000;
    ret = swr_alloc_set_opts2(&_swrCtx,
                              &outLayout,
                              AV_SAMPLE_FMT_FLT,
                              outSampleRate,
                              &inLayout,
                              _audioCtx->sample_fmt,
                              outSampleRate,
                              0,
                              NULL);
    av_channel_layout_uninit(&outLayout);
    av_channel_layout_uninit(&inLayout);

    if (ret < 0 || !_swrCtx || swr_init(_swrCtx) < 0) {
        if (error) {
            *error = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                         code:-4
                                     userInfo:@{NSLocalizedDescriptionKey: @"Failed to initialize audio resampler (libswresample)"}];
        }
        return NO;
    }

    return YES;
}

- (void)openSubtitleDecoderForStreamIndex:(int)streamIndex {
    if (_subtitleCtx) {
        avcodec_free_context(&_subtitleCtx);
    }
    if (streamIndex < 0 || !_formatCtx || streamIndex >= (int)_formatCtx->nb_streams) {
        return;
    }
    AVStream *stream = _formatCtx->streams[streamIndex];
    const AVCodec *codec = avcodec_find_decoder(stream->codecpar->codec_id);
    if (!codec) {
        return;
    }
    _subtitleCtx = avcodec_alloc_context3(codec);
    if (_subtitleCtx && avcodec_parameters_to_context(_subtitleCtx, stream->codecpar) >= 0) {
        if (avcodec_open2(_subtitleCtx, codec, NULL) < 0) {
            avcodec_free_context(&_subtitleCtx);
        }
    }
}

- (SaltFFmpegMediaSummary *)buildMediaSummary {
    SaltFFmpegMediaSummary *summary = [[SaltFFmpegMediaSummary alloc] init];
    summary.formatName = _formatCtx->iformat && _formatCtx->iformat->name
        ? [NSString stringWithUTF8String:_formatCtx->iformat->name]
        : @"unknown";
    summary.durationSeconds = (_formatCtx->duration != AV_NOPTS_VALUE && _formatCtx->duration > 0)
        ? (double)_formatCtx->duration / (double)AV_TIME_BASE
        : 0.0;
    summary.bitrate = _formatCtx->bit_rate;
    summary.activeVideoStreamIndex = _videoStreamIndex;
    summary.activeAudioStreamIndex = _audioStreamIndex;
    summary.activeSubtitleStreamIndex = _subtitleStreamIndex;
    summary.activeVideoDecoderName = _activeVideoDecoderName ?: @"None";
    summary.isUsingHardwareVideoDecode = _isUsingHardwareVideoDecode;
    summary.requiresExternalVideoDecoder = _videoExternalCodec;

    NSMutableArray<SaltFFmpegTrackSummary *> *tracks = [NSMutableArray array];
    for (unsigned int i = 0; i < _formatCtx->nb_streams; i++) {
        AVStream *st = _formatCtx->streams[i];
        AVCodecParameters *par = st->codecpar;
        SaltFFmpegTrackSummary *t = [[SaltFFmpegTrackSummary alloc] init];
        t.streamIndex = (NSInteger)i;
        switch (par->codec_type) {
            case AVMEDIA_TYPE_VIDEO: t.kind = SaltFFmpegTrackKindVideo; break;
            case AVMEDIA_TYPE_AUDIO: t.kind = SaltFFmpegTrackKindAudio; break;
            case AVMEDIA_TYPE_SUBTITLE: t.kind = SaltFFmpegTrackKindSubtitle; break;
            default: t.kind = SaltFFmpegTrackKindOther; break;
        }
        const char *cname = avcodec_get_name(par->codec_id);
        t.codecName = cname ? [NSString stringWithUTF8String:cname] : @"unknown";
        t.codecTagString = SaltFourCCString(par->codec_tag);

        AVDictionaryEntry *lang = av_dict_get(st->metadata, "language", NULL, 0);
        if (lang && lang->value) {
            t.language = [NSString stringWithUTF8String:lang->value];
        }
        AVDictionaryEntry *title = av_dict_get(st->metadata, "title", NULL, 0);
        if (title && title->value) {
            t.title = [NSString stringWithUTF8String:title->value];
        }

        t.width = par->width;
        t.height = par->height;
        AVRational fr = av_guess_frame_rate(_formatCtx, st, NULL);
        t.frameRate = (fr.den > 0 && fr.num > 0) ? av_q2d(fr) : 0.0;
        const AVPixFmtDescriptor *pixDesc = av_pix_fmt_desc_get((enum AVPixelFormat)par->format);
        t.bitDepth = pixDesc && pixDesc->nb_components > 0 ? pixDesc->comp[0].depth : 8;
        t.sampleRate = par->sample_rate;
        t.channels = par->ch_layout.nb_channels;
        t.bitrate = par->bit_rate;
        t.isDefault = (st->disposition & AV_DISPOSITION_DEFAULT) != 0;
        t.isForced = (st->disposition & AV_DISPOSITION_FORCED) != 0;
        if (par->extradata && par->extradata_size > 0) {
            t.extradata = [NSData dataWithBytes:par->extradata length:(NSUInteger)par->extradata_size];
        }

        // Color / HDR / Dolby Vision side data inspection
        if (par->color_primaries != AVCOL_PRI_UNSPECIFIED) {
            const char *pri = av_color_primaries_name(par->color_primaries);
            t.colorPrimaries = pri ? [NSString stringWithUTF8String:pri] : nil;
        }
        if (par->color_trc != AVCOL_TRC_UNSPECIFIED) {
            const char *trc = av_color_transfer_name(par->color_trc);
            t.colorTransfer = trc ? [NSString stringWithUTF8String:trc] : nil;
            t.isHDR10 = (par->color_trc == AVCOL_TRC_SMPTE2084);
            t.isHLG = (par->color_trc == AVCOL_TRC_ARIB_STD_B67);
        }

        const AVPacketSideData *doviSD = av_packet_side_data_get(par->coded_side_data,
                                                                 par->nb_coded_side_data,
                                                                 AV_PKT_DATA_DOVI_CONF);
        if (doviSD && doviSD->size >= sizeof(AVDOVIDecoderConfigurationRecord)) {
            const AVDOVIDecoderConfigurationRecord *dovi = (const AVDOVIDecoderConfigurationRecord *)doviSD->data;
            t.hasDolbyVision = YES;
            t.dolbyVisionProfile = dovi->dv_profile;
            t.dolbyVisionLevel = dovi->dv_level;
            t.dolbyVisionCompatibilityID = dovi->dv_bl_signal_compatibility_id;
        } else {
            NSString *lowerTag = t.codecTagString.lowercaseString;
            if ([lowerTag isEqualToString:@"dvh1"] || [lowerTag isEqualToString:@"dvhe"] || [lowerTag isEqualToString:@"dav1"]) {
                t.hasDolbyVision = YES;
                t.dolbyVisionProfile = [lowerTag isEqualToString:@"dav1"] ? 10 : 8;
            }
        }

        // Detect Dolby Atmos candidates (E-AC-3 JOC / AC-4 / TrueHD Atmos)
        if (par->codec_id == AV_CODEC_ID_AC4 || [t.codecTagString.lowercaseString isEqualToString:@"ac-4"]) {
            t.isDolbyAtmosCandidate = YES;
        } else if (par->codec_id == AV_CODEC_ID_EAC3 && (par->profile == AV_PROFILE_EAC3_DDP_ATMOS || par->ch_layout.nb_channels >= 6)) {
            t.isDolbyAtmosCandidate = YES;
        } else if (par->codec_id == AV_CODEC_ID_TRUEHD && par->ch_layout.nb_channels >= 6) {
            t.isDolbyAtmosCandidate = YES;
        }

        [tracks addObject:t];
    }
    summary.tracks = tracks;

    NSMutableArray<SaltFFmpegChapterSummary *> *chapters = [NSMutableArray array];
    for (unsigned int i = 0; i < _formatCtx->nb_chapters; i++) {
        AVChapter *ch = _formatCtx->chapters[i];
        SaltFFmpegChapterSummary *cs = [[SaltFFmpegChapterSummary alloc] init];
        AVDictionaryEntry *ctitle = av_dict_get(ch->metadata, "title", NULL, 0);
        cs.title = (ctitle && ctitle->value)
            ? [NSString stringWithUTF8String:ctitle->value]
            : [NSString stringWithFormat:@"Chapter %u", i + 1];
        double tb = av_q2d(ch->time_base);
        cs.startSeconds = (double)ch->start * tb;
        cs.endSeconds = (double)ch->end * tb;
        [chapters addObject:cs];
    }
    summary.chapters = chapters;

    return summary;
}

// MARK: - Software Frame -> CVPixelBufferPool Conversion (8-bit NV12 & 10-bit P010 HDR)

- (BOOL)ensurePixelBufferPoolForWidth:(int)width height:(int)height pixelFormat:(OSType)pixFmt {
    if (_pixelBufferPool && _poolWidth == width && _poolHeight == height && _poolPixelFormat == pixFmt) {
        return YES;
    }
    if (_pixelBufferPool) {
        CVPixelBufferPoolRelease(_pixelBufferPool);
        _pixelBufferPool = NULL;
    }

    NSDictionary *poolAttrs = @{
        (id)kCVPixelBufferPoolMinimumBufferCountKey: @6
    };
    NSDictionary *bufAttrs = @{
        (id)kCVPixelBufferPixelFormatTypeKey: @(pixFmt),
        (id)kCVPixelBufferWidthKey: @(width),
        (id)kCVPixelBufferHeightKey: @(height),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{},
        (id)kCVPixelBufferMetalCompatibilityKey: @YES
    };

    CVReturn status = CVPixelBufferPoolCreate(kCFAllocatorDefault,
                                              (__bridge CFDictionaryRef)poolAttrs,
                                              (__bridge CFDictionaryRef)bufAttrs,
                                              &_pixelBufferPool);
    if (status != kCVReturnSuccess) {
        _pixelBufferPool = NULL;
        return NO;
    }
    _poolWidth = width;
    _poolHeight = height;
    _poolPixelFormat = pixFmt;
    return YES;
}

- (nullable CVPixelBufferRef)pixelBufferFromAVFrame:(AVFrame *)frame {
    // Fast Zero-Copy Path: Hardware VideoToolbox frame already wraps a CVPixelBufferRef in data[3]
    if (frame->format == AV_PIX_FMT_VIDEOTOOLBOX && frame->data[3] != NULL) {
        CVPixelBufferRef hwBuf = (CVPixelBufferRef)frame->data[3];
        av_vt_pixbuf_set_attachments(NULL, hwBuf, frame);
        return CVPixelBufferRetain(hwBuf);
    }

    int width = frame->width;
    int height = frame->height;
    if (width <= 0 || height <= 0) {
        return NULL;
    }

    const AVPixFmtDescriptor *desc = av_pix_fmt_desc_get((enum AVPixelFormat)frame->format);
    BOOL is10Bit = desc && desc->nb_components > 0 && desc->comp[0].depth > 8;
    BOOL isFullRange = (frame->color_range == AVCOL_RANGE_JPEG);

    OSType cvFmt;
    enum AVPixelFormat dstAvFmt;
    if (is10Bit) {
        cvFmt = isFullRange
            ? kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
            : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
        dstAvFmt = AV_PIX_FMT_P010LE;
    } else {
        cvFmt = isFullRange
            ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
        dstAvFmt = AV_PIX_FMT_NV12;
    }

    if (![self ensurePixelBufferPoolForWidth:width height:height pixelFormat:cvFmt]) {
        return NULL;
    }

    CVPixelBufferRef pixelBuffer = NULL;
    if (CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, _pixelBufferPool, &pixelBuffer) != kCVReturnSuccess || !pixelBuffer) {
        return NULL;
    }

    CVPixelBufferLockBaseAddress(pixelBuffer, 0);

    uint8_t *dstData[4] = {
        (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
        (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1),
        NULL,
        NULL
    };
    int dstLinesize[4] = {
        (int)CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0),
        (int)CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1),
        0,
        0
    };

    _swsCtx = sws_getCachedContext(_swsCtx,
                                   width, height, (enum AVPixelFormat)frame->format,
                                   width, height, dstAvFmt,
                                   SWS_BILINEAR, NULL, NULL, NULL);
    if (_swsCtx) {
        sws_scale(_swsCtx,
                  (const uint8_t * const *)frame->data,
                  frame->linesize,
                  0,
                  height,
                  dstData,
                  dstLinesize);
    }

    CVPixelBufferUnlockBaseAddress(pixelBuffer, 0);
    av_vt_pixbuf_set_attachments(NULL, pixelBuffer, frame);
    return pixelBuffer;
}

// MARK: - Main Packet Read / Decode Pump

- (SaltFFmpegDecodedOutput *)readNextOutputWithError:(NSError * _Nullable * _Nullable)error {
    if (_pendingOutputs.count > 0) {
        SaltFFmpegDecodedOutput *next = _pendingOutputs.firstObject;
        [_pendingOutputs removeObjectAtIndex:0];
        return next;
    }

    if (!_formatCtx || !_packet) {
        SaltFFmpegDecodedOutput *eof = [[SaltFFmpegDecodedOutput alloc] init];
        eof.kind = SaltFFmpegOutputKindEOF;
        return eof;
    }

    while (YES) {
        av_packet_unref(_packet);
        int readRet = av_read_frame(_formatCtx, _packet);
        if (readRet == AVERROR_EOF) {
            SaltFFmpegDecodedOutput *eof = [[SaltFFmpegDecodedOutput alloc] init];
            eof.kind = SaltFFmpegOutputKindEOF;
            return eof;
        }
        if (readRet < 0) {
            if (error) {
                *error = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                             code:readRet
                                         userInfo:@{NSLocalizedDescriptionKey: SaltFFmpegErrorString(readRet)}];
            }
            SaltFFmpegDecodedOutput *eof = [[SaltFFmpegDecodedOutput alloc] init];
            eof.kind = SaltFFmpegOutputKindEOF;
            return eof;
        }

        int streamIdx = _packet->stream_index;
        AVStream *stream = _formatCtx->streams[streamIdx];
        double tb = av_q2d(stream->time_base);

        // 1. Video Stream
        if (streamIdx == _videoStreamIndex) {
            if (_videoExternalCodec) {
                SaltFFmpegDecodedOutput *ext = [[SaltFFmpegDecodedOutput alloc] init];
                ext.kind = SaltFFmpegOutputKindExternalVideoPacket;
                int64_t pts = _packet->pts != AV_NOPTS_VALUE ? _packet->pts : _packet->dts;
                ext.ptsSeconds = pts != AV_NOPTS_VALUE ? (double)pts * tb : 0.0;
                ext.durationSeconds = _packet->duration > 0 ? (double)_packet->duration * tb : (1.0 / 30.0);
                ext.isKeyFrame = (_packet->flags & AV_PKT_FLAG_KEY) != 0;
                ext.externalPacketData = [NSData dataWithBytes:_packet->data length:(NSUInteger)_packet->size];
                return ext;
            }

            if (!_videoCtx) continue;
            int sendRet = avcodec_send_packet(_videoCtx, _packet);
            if (sendRet < 0 && sendRet != AVERROR(EAGAIN)) {
                continue;
            }

            while (YES) {
                av_frame_unref(_videoFrame);
                int recvRet = avcodec_receive_frame(_videoCtx, _videoFrame);
                if (recvRet == AVERROR(EAGAIN) || recvRet == AVERROR_EOF) {
                    break;
                }
                if (recvRet < 0) {
                    break;
                }

                CVPixelBufferRef pb = [self pixelBufferFromAVFrame:_videoFrame];
                if (!pb) continue;

                SaltFFmpegDecodedOutput *out = [[SaltFFmpegDecodedOutput alloc] init];
                out.kind = SaltFFmpegOutputKindVideoFrame;
                int64_t bestPTS = _videoFrame->best_effort_timestamp;
                out.ptsSeconds = bestPTS != AV_NOPTS_VALUE ? (double)bestPTS * tb : 0.0;
                out.durationSeconds = _videoFrame->duration > 0
                    ? (double)_videoFrame->duration * tb
                    : (1.0 / MAX(1.0, self.summary.tracks.firstObject.frameRate));
                out.isKeyFrame = (_videoFrame->flags & AV_FRAME_FLAG_KEY) != 0;
                out.isHardwareDecoded = (_videoFrame->format == AV_PIX_FMT_VIDEOTOOLBOX);
                out.hasDolbyVisionRPU = (av_frame_get_side_data(_videoFrame, AV_FRAME_DATA_DOVI_RPU_BUFFER) != NULL
                                         || av_frame_get_side_data(_videoFrame, AV_FRAME_DATA_DOVI_METADATA) != NULL);
                out.pixelBuffer = pb;
                CVPixelBufferRelease(pb);
                [_pendingOutputs addObject:out];
            }

            if (_pendingOutputs.count > 0) {
                SaltFFmpegDecodedOutput *first = _pendingOutputs.firstObject;
                [_pendingOutputs removeObjectAtIndex:0];
                return first;
            }
        }
        // 2. Audio Stream
        else if (streamIdx == _audioStreamIndex) {
            if (_audioPassthroughAC4 || _audioPassthroughEAC3) {
                SaltFFmpegDecodedOutput *comp = [[SaltFFmpegDecodedOutput alloc] init];
                comp.kind = _audioPassthroughAC4
                    ? SaltFFmpegOutputKindAudioCompressedAC4
                    : SaltFFmpegOutputKindAudioCompressedEAC3;
                int64_t pts = _packet->pts != AV_NOPTS_VALUE ? _packet->pts : _packet->dts;
                comp.ptsSeconds = pts != AV_NOPTS_VALUE ? (double)pts * tb : 0.0;
                comp.durationSeconds = _packet->duration > 0 ? (double)_packet->duration * tb : 0.032;
                comp.audioData = [NSData dataWithBytes:_packet->data length:(NSUInteger)_packet->size];
                comp.audioSampleRate = stream->codecpar->sample_rate > 0 ? stream->codecpar->sample_rate : 48000;
                comp.audioChannelCount = stream->codecpar->ch_layout.nb_channels > 0 ? stream->codecpar->ch_layout.nb_channels : 2;
                return comp;
            }

            if (!_audioCtx || !_swrCtx) continue;
            int sendRet = avcodec_send_packet(_audioCtx, _packet);
            if (sendRet < 0 && sendRet != AVERROR(EAGAIN)) {
                continue;
            }

            while (YES) {
                av_frame_unref(_audioFrame);
                int recvRet = avcodec_receive_frame(_audioCtx, _audioFrame);
                if (recvRet == AVERROR(EAGAIN) || recvRet == AVERROR_EOF || recvRet < 0) {
                    break;
                }

                int outChannels = _audioCtx->ch_layout.nb_channels > 0 ? MIN(_audioCtx->ch_layout.nb_channels, 8) : 2;
                int outSampleRate = _audioCtx->sample_rate > 0 ? _audioCtx->sample_rate : 48000;
                int maxOutSamples = (int)av_rescale_rnd(swr_get_delay(_swrCtx, outSampleRate) + _audioFrame->nb_samples,
                                                        outSampleRate,
                                                        outSampleRate,
                                                        AV_ROUND_UP);
                if (maxOutSamples <= 0) continue;

                size_t byteCount = (size_t)maxOutSamples * (size_t)outChannels * sizeof(float);
                NSMutableData *pcm = [NSMutableData dataWithLength:byteCount];
                uint8_t *outPlanes[1] = { (uint8_t *)pcm.mutableBytes };

                int convertedSamples = swr_convert(_swrCtx,
                                                   outPlanes,
                                                   maxOutSamples,
                                                   (const uint8_t **)_audioFrame->extended_data,
                                                   _audioFrame->nb_samples);
                if (convertedSamples <= 0) continue;

                pcm.length = (NSUInteger)convertedSamples * (NSUInteger)outChannels * sizeof(float);
                SaltFFmpegDecodedOutput *out = [[SaltFFmpegDecodedOutput alloc] init];
                out.kind = SaltFFmpegOutputKindAudioPCM;
                int64_t bestPTS = _audioFrame->best_effort_timestamp;
                out.ptsSeconds = bestPTS != AV_NOPTS_VALUE ? (double)bestPTS * tb : 0.0;
                out.durationSeconds = (double)convertedSamples / (double)outSampleRate;
                out.audioData = pcm;
                out.audioSampleRate = outSampleRate;
                out.audioChannelCount = outChannels;
                out.audioFrameCount = convertedSamples;
                [_pendingOutputs addObject:out];
            }

            if (_pendingOutputs.count > 0) {
                SaltFFmpegDecodedOutput *first = _pendingOutputs.firstObject;
                [_pendingOutputs removeObjectAtIndex:0];
                return first;
            }
        }
        // 3. Subtitle Stream
        else if (streamIdx == _subtitleStreamIndex && _subtitleCtx) {
            AVSubtitle sub;
            int gotSub = 0;
            int subRet = avcodec_decode_subtitle2(_subtitleCtx, &sub, &gotSub, _packet);
            if (subRet >= 0 && gotSub) {
                NSMutableArray<NSString *> *lines = [NSMutableArray array];
                for (unsigned int r = 0; r < sub.num_rects; r++) {
                    AVSubtitleRect *rect = sub.rects[r];
                    if (rect->text) {
                        NSString *txt = [NSString stringWithUTF8String:rect->text];
                        if (txt.length > 0) [lines addObject:txt];
                    } else if (rect->ass) {
                        NSString *txt = SaltStripASSFormatting([NSString stringWithUTF8String:rect->ass]);
                        if (txt.length > 0) [lines addObject:txt];
                    }
                }
                double startSec = _packet->pts != AV_NOPTS_VALUE ? (double)_packet->pts * tb : 0.0;
                double durSec = sub.end_display_time > sub.start_display_time
                    ? (double)(sub.end_display_time - sub.start_display_time) / 1000.0
                    : (_packet->duration > 0 ? (double)_packet->duration * tb : 3.0);
                avsubtitle_free(&sub);

                if (lines.count > 0) {
                    SaltFFmpegDecodedOutput *cue = [[SaltFFmpegDecodedOutput alloc] init];
                    cue.kind = SaltFFmpegOutputKindSubtitleCue;
                    cue.ptsSeconds = startSec;
                    cue.durationSeconds = durSec;
                    cue.subtitleText = [lines componentsJoinedByString:@"\n"];
                    return cue;
                }
            }
        }
    }
}

// MARK: - Seeking & Live Track Switching

- (BOOL)seekToSeconds:(double)seconds error:(NSError * _Nullable * _Nullable)error {
    if (!_formatCtx) return NO;
    [_pendingOutputs removeAllObjects];

    int64_t targetTS = (int64_t)(MAX(0.0, seconds) * (double)AV_TIME_BASE);
    int ret = av_seek_frame(_formatCtx, -1, targetTS, AVSEEK_FLAG_BACKWARD);
    if (ret < 0) {
        if (error) {
            *error = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                         code:ret
                                     userInfo:@{NSLocalizedDescriptionKey: SaltFFmpegErrorString(ret)}];
        }
        return NO;
    }

    if (_videoCtx) avcodec_flush_buffers(_videoCtx);
    if (_audioCtx) avcodec_flush_buffers(_audioCtx);
    if (_subtitleCtx) avcodec_flush_buffers(_subtitleCtx);
    return YES;
}

- (BOOL)selectAudioStreamIndex:(NSInteger)streamIndex error:(NSError * _Nullable * _Nullable)error {
    if (!_formatCtx || streamIndex < 0 || streamIndex >= (NSInteger)_formatCtx->nb_streams) {
        return NO;
    }
    _audioStreamIndex = (int)streamIndex;
    BOOL ok = [self openAudioDecoderForStreamIndex:_audioStreamIndex error:error];
    self.summary = [self buildMediaSummary];
    return ok;
}

- (BOOL)selectSubtitleStreamIndex:(NSInteger)streamIndex error:(NSError * _Nullable * _Nullable)error {
    if (!_formatCtx) return NO;
    if (streamIndex < 0) {
        _subtitleStreamIndex = -1;
        if (_subtitleCtx) avcodec_free_context(&_subtitleCtx);
        self.summary = [self buildMediaSummary];
        return YES;
    }
    if (streamIndex >= (NSInteger)_formatCtx->nb_streams) return NO;
    _subtitleStreamIndex = (int)streamIndex;
    [self openSubtitleDecoderForStreamIndex:_subtitleStreamIndex];
    self.summary = [self buildMediaSummary];
    return YES;
}

- (void)close {
    [_pendingOutputs removeAllObjects];

    if (_packet) av_packet_free(&_packet);
    if (_videoFrame) av_frame_free(&_videoFrame);
    if (_audioFrame) av_frame_free(&_audioFrame);
    if (_swrCtx) swr_free(&_swrCtx);
    if (_swsCtx) {
        sws_freeContext(_swsCtx);
        _swsCtx = NULL;
    }
    if (_videoCtx) avcodec_free_context(&_videoCtx);
    if (_audioCtx) avcodec_free_context(&_audioCtx);
    if (_subtitleCtx) avcodec_free_context(&_subtitleCtx);
    if (_hwDeviceCtx) av_buffer_unref(&_hwDeviceCtx);
    if (_formatCtx) avformat_close_input(&_formatCtx);
    if (_pixelBufferPool) {
        CVPixelBufferPoolRelease(_pixelBufferPool);
        _pixelBufferPool = NULL;
    }
    _videoStreamIndex = -1;
    _audioStreamIndex = -1;
    _subtitleStreamIndex = -1;
    _isUsingHardwareVideoDecode = NO;
    _videoExternalCodec = NO;
    _audioPassthroughAC4 = NO;
    _audioPassthroughEAC3 = NO;
    self.isOpen = NO;
}

@end

// MARK: - SaltFFmpegToolkit (FFmpegKit / FFprobeKit Async Facade)

@implementation SaltFFmpegToolkit

+ (NSString *)ffmpegVersionString {
    const char *ver = av_version_info();
    return ver ? [NSString stringWithUTF8String:ver] : @"FFmpeg 9.0.2";
}

+ (NSArray<NSString *> *)availableCodecCapabilities {
    NSMutableArray<NSString *> *caps = [NSMutableArray array];
    NSArray<NSString *> *names = @[
        @"h264_videotoolbox", @"hevc_videotoolbox", @"prores_videotoolbox",
        @"libdav1d", @"libsvtav1", @"libvpx-vp9", @"vvc", @"libvvenc",
        @"aac_at", @"alac_at", @"libopus", @"flac", @"eac3"
    ];
    for (NSString *name in names) {
        BOOL hasDec = avcodec_find_decoder_by_name(name.UTF8String) != NULL;
        BOOL hasEnc = avcodec_find_encoder_by_name(name.UTF8String) != NULL;
        if (hasDec || hasEnc) {
            NSString *mode = (hasDec && hasEnc) ? @"dec/enc" : (hasDec ? @"dec" : @"enc");
            [caps addObject:[NSString stringWithFormat:@"%@ (%@)", name, mode]];
        }
    }
    return caps;
}

+ (void)probeJSONForInput:(NSString *)inputPathOrURL
               completion:(void (^)(NSString * _Nullable jsonOutput, NSError * _Nullable error))completion {
    NSArray<NSString *> *args = @[
        @"-v", @"quiet",
        @"-print_format", @"json",
        @"-show_format",
        @"-show_streams",
        @"-show_chapters",
        inputPathOrURL
    ];
    [FFprobeKit executeWithArgumentsAsync:args withCompleteCallback:^(FFprobeSession *session) {
        ReturnCode *rc = [session getReturnCode];
        if ([ReturnCode isSuccess:rc]) {
            NSString *output = [session getOutput];
            completion(output, nil);
        } else {
            NSString *msg = [session getFailStackTrace] ?: [session getOutput] ?: @"FFprobe failed";
            NSError *err = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                               code:[rc getValue]
                                           userInfo:@{NSLocalizedDescriptionKey: msg}];
            completion(nil, err);
        }
    }];
}

+ (long)executeAsyncWithArguments:(NSArray<NSString *> *)arguments
                       onProgress:(void (^ _Nullable)(SaltFFmpegTranscodeStatistics *stats))progressHandler
                            onLog:(void (^ _Nullable)(NSString *message))logHandler
                       onComplete:(void (^)(BOOL success, BOOL cancelled, NSInteger returnCode, NSString * _Nullable outputLog))completionHandler {
    FFmpegSession *session = [FFmpegKit executeWithArgumentsAsync:arguments
        withCompleteCallback:^(FFmpegSession *completedSession) {
            ReturnCode *rc = [completedSession getReturnCode];
            BOOL isSuccess = [ReturnCode isSuccess:rc];
            BOOL isCancel = [ReturnCode isCancel:rc];
            NSInteger code = rc ? [rc getValue] : -1;
            NSString *output = [completedSession getOutput];
            completionHandler(isSuccess, isCancel, code, output);
        }
        withLogCallback:^(Log *log) {
            if (logHandler && log) {
                NSString *msg = [log getMessage];
                if (msg) logHandler(msg);
            }
        }
        withStatisticsCallback:^(Statistics *statistics) {
            if (progressHandler && statistics) {
                SaltFFmpegTranscodeStatistics *s = [[SaltFFmpegTranscodeStatistics alloc] init];
                s.sessionId = [statistics getSessionId];
                s.videoFrameNumber = [statistics getVideoFrameNumber];
                s.videoFps = [statistics getVideoFps];
                s.bitrateKbps = [statistics getBitrate];
                s.timeMilliseconds = [statistics getTime];
                s.speed = [statistics getSpeed];
                s.outputSizeBytes = [statistics getSize];
                progressHandler(s);
            }
        }];
    return [session getSessionId];
}

+ (void)cancelSession:(long)sessionId {
    [FFmpegKit cancel:sessionId];
}

+ (void)cancelAllSessions {
    [FFmpegKit cancel];
}

@end

#else

@interface SaltFFmpegDemuxDecoder ()
@property (nonatomic, strong, readwrite, nullable) SaltFFmpegMediaSummary *summary;
@property (nonatomic, assign, readwrite) BOOL isOpen;
@property (nonatomic, assign, readwrite) BOOL enableEAC3Passthrough;
@end

@implementation SaltFFmpegDemuxDecoder

+ (void)registerSupplementalHardwareDecoders {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        if (@available(iOS 26.2, *)) {
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9);
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1);
        }
    });
}

- (BOOL)openWithURLString:(NSString *)urlString
     preferHardwareDecode:(BOOL)preferHardware
    enableEAC3Passthrough:(BOOL)enableEAC3Passthrough
                    error:(NSError * _Nullable * _Nullable)error {
    (void)urlString;
    (void)preferHardware;
    self.enableEAC3Passthrough = enableEAC3Passthrough;
    self.isOpen = NO;
    self.summary = nil;
    if (error) {
        *error = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                     code:-100
                                 userInfo:@{NSLocalizedDescriptionKey: @"FFmpeg runtime is not bundled in this build. Run Scripts/build-ffmpeg-ios.sh to enable FFmpeg playback."}];
    }
    return NO;
}

- (SaltFFmpegDecodedOutput *)readNextOutputWithError:(NSError * _Nullable * _Nullable)error {
    (void)error;
    SaltFFmpegDecodedOutput *eof = [[SaltFFmpegDecodedOutput alloc] init];
    eof.kind = SaltFFmpegOutputKindEOF;
    return eof;
}

- (BOOL)seekToSeconds:(double)seconds error:(NSError * _Nullable * _Nullable)error {
    (void)seconds;
    (void)error;
    return NO;
}

- (BOOL)selectAudioStreamIndex:(NSInteger)streamIndex error:(NSError * _Nullable * _Nullable)error {
    (void)streamIndex;
    (void)error;
    return NO;
}

- (BOOL)selectSubtitleStreamIndex:(NSInteger)streamIndex error:(NSError * _Nullable * _Nullable)error {
    (void)streamIndex;
    (void)error;
    return NO;
}

- (void)close {
    self.isOpen = NO;
    self.summary = nil;
}

@end

@implementation SaltFFmpegToolkit

+ (NSString *)ffmpegVersionString {
    return @"Native AVFoundation (FFmpeg Not Bundled)";
}

+ (NSArray<NSString *> *)availableCodecCapabilities {
    return @[];
}

+ (void)probeJSONForInput:(NSString *)inputPathOrURL
               completion:(void (^)(NSString * _Nullable jsonOutput, NSError * _Nullable error))completion {
    (void)inputPathOrURL;
    NSError *err = [NSError errorWithDomain:SaltFFmpegErrorDomain
                                       code:-100
                                   userInfo:@{NSLocalizedDescriptionKey: @"FFprobe runtime is not bundled in this build."}];
    completion(nil, err);
}

+ (long)executeAsyncWithArguments:(NSArray<NSString *> *)arguments
                       onProgress:(void (^ _Nullable)(SaltFFmpegTranscodeStatistics *stats))progressHandler
                            onLog:(void (^ _Nullable)(NSString *message))logHandler
                       onComplete:(void (^)(BOOL success, BOOL cancelled, NSInteger returnCode, NSString * _Nullable outputLog))completionHandler {
    (void)arguments;
    (void)progressHandler;
    (void)logHandler;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        completionHandler(NO, NO, -100, @"FFmpeg runtime is not bundled in this build. Run Scripts/build-ffmpeg-ios.sh to enable on-device encoding.");
    });
    return 0;
}

+ (void)cancelSession:(long)sessionId {
    (void)sessionId;
}

+ (void)cancelAllSessions {
}

@end

#endif
