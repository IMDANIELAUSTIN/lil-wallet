//
//  SaltFFmpegDemuxDecoder.h
//  SaltMediaCore
//
//  Direct libavformat + libavcodec + libswresample + VideoToolbox real-time
//  demux & decode bridge, plus clean FFmpegKit / FFprobeKit wrappers for
//  on-device probing, transcoding, and archival remuxing.
//

#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreMedia/CoreMedia.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SaltFFmpegTrackKind) {
    SaltFFmpegTrackKindVideo = 0,
    SaltFFmpegTrackKindAudio = 1,
    SaltFFmpegTrackKindSubtitle = 2,
    SaltFFmpegTrackKindOther = 3
};

typedef NS_ENUM(NSInteger, SaltFFmpegOutputKind) {
    SaltFFmpegOutputKindNone = 0,
    SaltFFmpegOutputKindVideoFrame = 1,
    SaltFFmpegOutputKindAudioPCM = 2,
    SaltFFmpegOutputKindAudioCompressedEAC3 = 3,
    SaltFFmpegOutputKindAudioCompressedAC4 = 4,
    SaltFFmpegOutputKindSubtitleCue = 5,
    SaltFFmpegOutputKindExternalVideoPacket = 6,
    SaltFFmpegOutputKindEOF = 7
};

@interface SaltFFmpegTrackSummary : NSObject
@property (nonatomic, assign) NSInteger streamIndex;
@property (nonatomic, assign) SaltFFmpegTrackKind kind;
@property (nonatomic, copy) NSString *codecName;
@property (nonatomic, copy) NSString *codecTagString;
@property (nonatomic, copy, nullable) NSString *language;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, assign) NSInteger width;
@property (nonatomic, assign) NSInteger height;
@property (nonatomic, assign) double frameRate;
@property (nonatomic, assign) NSInteger bitDepth;
@property (nonatomic, assign) NSInteger sampleRate;
@property (nonatomic, assign) NSInteger channels;
@property (nonatomic, assign) int64_t bitrate;
@property (nonatomic, assign) BOOL isDefault;
@property (nonatomic, assign) BOOL isForced;
@property (nonatomic, assign) BOOL hasDolbyVision;
@property (nonatomic, assign) NSInteger dolbyVisionProfile;
@property (nonatomic, assign) NSInteger dolbyVisionLevel;
@property (nonatomic, assign) NSInteger dolbyVisionCompatibilityID;
@property (nonatomic, assign) BOOL isHDR10;
@property (nonatomic, assign) BOOL isHLG;
@property (nonatomic, assign) BOOL isDolbyAtmosCandidate;
@property (nonatomic, copy, nullable) NSString *colorPrimaries;
@property (nonatomic, copy, nullable) NSString *colorTransfer;
@property (nonatomic, copy, nullable) NSData *extradata;
@end

@interface SaltFFmpegChapterSummary : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) double startSeconds;
@property (nonatomic, assign) double endSeconds;
@end

@interface SaltFFmpegMediaSummary : NSObject
@property (nonatomic, copy) NSString *formatName;
@property (nonatomic, assign) double durationSeconds;
@property (nonatomic, assign) int64_t bitrate;
@property (nonatomic, assign) NSInteger activeVideoStreamIndex;
@property (nonatomic, assign) NSInteger activeAudioStreamIndex;
@property (nonatomic, assign) NSInteger activeSubtitleStreamIndex;
@property (nonatomic, copy) NSString *activeVideoDecoderName;
@property (nonatomic, assign) BOOL isUsingHardwareVideoDecode;
@property (nonatomic, assign) BOOL requiresExternalVideoDecoder;
@property (nonatomic, copy) NSArray<SaltFFmpegTrackSummary *> *tracks;
@property (nonatomic, copy) NSArray<SaltFFmpegChapterSummary *> *chapters;
@end

@interface SaltFFmpegDecodedOutput : NSObject
@property (nonatomic, assign) SaltFFmpegOutputKind kind;
@property (nonatomic, assign) double ptsSeconds;
@property (nonatomic, assign) double durationSeconds;
@property (nonatomic, assign) BOOL isKeyFrame;
@property (nonatomic, assign) BOOL isHardwareDecoded;
@property (nonatomic, assign) BOOL hasDolbyVisionRPU;
/// Retained CVPixelBufferRef for kind == SaltFFmpegOutputKindVideoFrame (auto-released on dealloc).
@property (nonatomic, assign, nullable) CVPixelBufferRef pixelBuffer;
@property (nonatomic, copy, nullable) NSData *audioData;
@property (nonatomic, assign) NSInteger audioSampleRate;
@property (nonatomic, assign) NSInteger audioChannelCount;
@property (nonatomic, assign) NSInteger audioFrameCount;
@property (nonatomic, copy, nullable) NSString *subtitleText;
@property (nonatomic, copy, nullable) NSData *externalPacketData;
@end

@interface SaltFFmpegDemuxDecoder : NSObject

@property (nonatomic, readonly, nullable) SaltFFmpegMediaSummary *summary;
@property (nonatomic, readonly) BOOL isOpen;
@property (nonatomic, readonly) BOOL enableEAC3Passthrough;

/// Registers Apple VideoToolbox supplemental decoders (VP9 / AV1) when available on iOS 26.2+.
+ (void)registerSupplementalHardwareDecoders;

/// Opens a local file path or stream URL.
- (BOOL)openWithURLString:(NSString *)urlString
     preferHardwareDecode:(BOOL)preferHardware
    enableEAC3Passthrough:(BOOL)enableEAC3Passthrough
                    error:(NSError * _Nullable * _Nullable)error;

/// Reads and decodes the next video, audio, subtitle, or external-codec packet.
- (SaltFFmpegDecodedOutput *)readNextOutputWithError:(NSError * _Nullable * _Nullable)error;

/// Seeks to timestamp in seconds (backward keyframe seek + decoder flush).
- (BOOL)seekToSeconds:(double)seconds error:(NSError * _Nullable * _Nullable)error;

/// Hot-switches active audio track stream index.
- (BOOL)selectAudioStreamIndex:(NSInteger)streamIndex error:(NSError * _Nullable * _Nullable)error;

/// Hot-switches active subtitle track stream index (-1 disables subtitles).
- (BOOL)selectSubtitleStreamIndex:(NSInteger)streamIndex error:(NSError * _Nullable * _Nullable)error;

/// Closes all FFmpeg contexts and releases CVPixelBufferPool resources.
- (void)close;

@end

// MARK: - FFmpegKit / FFprobeKit Clean Objective-C Bridge

@interface SaltFFmpegTranscodeStatistics : NSObject
@property (nonatomic, assign) int64_t sessionId;
@property (nonatomic, assign) int videoFrameNumber;
@property (nonatomic, assign) float videoFps;
@property (nonatomic, assign) double bitrateKbps;
@property (nonatomic, assign) double timeMilliseconds;
@property (nonatomic, assign) double speed;
@property (nonatomic, assign) int64_t outputSizeBytes;
@end

@interface SaltFFmpegToolkit : NSObject

+ (NSString *)ffmpegVersionString;
+ (NSArray<NSString *> *)availableCodecCapabilities;

/// Runs ffprobe asynchronously and returns raw JSON string output.
+ (void)probeJSONForInput:(NSString *)inputPathOrURL
               completion:(void (^)(NSString * _Nullable jsonOutput, NSError * _Nullable error))completion;

/// Executes an FFmpegKit command asynchronously with progress statistics and log callbacks.
/// Returns the FFmpegKit session ID for cancellation.
+ (long)executeAsyncWithArguments:(NSArray<NSString *> *)arguments
                       onProgress:(void (^ _Nullable)(SaltFFmpegTranscodeStatistics *stats))progressHandler
                            onLog:(void (^ _Nullable)(NSString *message))logHandler
                       onComplete:(void (^)(BOOL success, BOOL cancelled, NSInteger returnCode, NSString * _Nullable outputLog))completionHandler;

+ (void)cancelSession:(long)sessionId;
+ (void)cancelAllSessions;

@end

NS_ASSUME_NONNULL_END
