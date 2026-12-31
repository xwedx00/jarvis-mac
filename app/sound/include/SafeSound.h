#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

/// AVFAudio raises exceptions when a device changes at the wrong moment, and Swift can't catch those: the app would end.
/// Here they become errors. Each call stands directly inside its @try, so that no Swift code is unwound.
@interface SafeSound : NSObject
+ (BOOL)tap:(AVAudioNode *)node
     frames:(AVAudioFrameCount)frames
     format:(nullable AVAudioFormat *)format
      block:(AVAudioNodeTapBlock)block
      error:(NSError **)error;
+ (BOOL)connect:(AVAudioNode *)from
             to:(AVAudioNode *)to
             in:(AVAudioEngine *)engine
         format:(nullable AVAudioFormat *)format
          error:(NSError **)error;
+ (BOOL)start:(AVAudioEngine *)engine error:(NSError **)error;
+ (BOOL)play:(AVAudioPlayerNode *)player error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
