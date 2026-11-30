//
//  SaltDAADecoder.h
//  Salt
//
//  Objective-C wrapper around Dolby Audio for Applications (DAA) SDK v3.5.7+,
//  adapted from DolbyLaboratories/DAAPlay with clean conditional compilation
//  via SALT_HAS_DOLBY_DAA_SDK so simulator and pre-license builds succeed cleanly.
//

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SaltDAADecoderInputType) {
    SaltDAADecoderInputTypeAC4Simple = 0, // .ac4 sync frames (0xAC40 / 0xAC41)
    SaltDAADecoderInputTypeAC4Raw    = 1, // Raw AC-4 frames demuxed from MP4 / MKV
    SaltDAADecoderInputTypeDDP       = 2  // Dolby Digital Plus (E-AC-3)
};

@interface SaltDAADecodedBlock : NSObject
@property (nonatomic, strong) AVAudioPCMBuffer *buffer;
@property (nonatomic, assign) NSInteger packetNumber;
@end

@interface SaltDAADecoder : NSObject

@property (nonatomic, class, readonly) BOOL isSDKIntegrated;
@property (nonatomic, copy, readonly) NSString *daaVersion;
@property (nonatomic, copy, readonly) NSString *daaAPIVersion;
@property (nonatomic, copy, readonly) NSString *coreDecoderVersion;
@property (nonatomic, assign, readonly) long long timeInSamples;
@property (nonatomic, assign, readonly) long long latencyInSamples;
@property (nonatomic, assign, readonly) long long startUpSamples;

- (BOOL)createDecoderFor:(SaltDAADecoderInputType)type
             isHeadphone:(BOOL)isHeadphone
           isVirtualized:(BOOL)isVirtualized;
- (BOOL)isReadyToDecode;
- (BOOL)decodeFrameData:(NSData *)data timestamp:(NSInteger)timestamp;
- (nullable SaltDAADecodedBlock *)nextBlock;
- (void)setHeadphoneEndpoint:(BOOL)isHeadphone;
- (void)setVirtualizerEnabled:(BOOL)enable;
- (void)setDialogEnhancementDB:(int)gainDB;
- (void)setOutputReferenceLevelLKFS:(int)orl;
- (void)end;

@end

NS_ASSUME_NONNULL_END
