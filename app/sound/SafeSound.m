#import "SafeSound.h"

static BOOL refused(NSException *exception, NSError **error) {
    if (error) {
        NSString *reason = exception.reason ?: exception.name;
        *error = [NSError errorWithDomain:@"local.jarvis.sound" code:1 userInfo:@{NSLocalizedDescriptionKey: reason}];
    }
    return NO;
}

@implementation SafeSound

+ (BOOL)tap:(AVAudioNode *)node
     frames:(AVAudioFrameCount)frames
     format:(AVAudioFormat *)format
      block:(AVAudioNodeTapBlock)block
      error:(NSError **)error {
    @try {
        [node installTapOnBus:0 bufferSize:frames format:format block:block];
        return YES;
    } @catch (NSException *exception) {
        return refused(exception, error);
    }
}

+ (BOOL)connect:(AVAudioNode *)from to:(AVAudioNode *)to in:(AVAudioEngine *)engine format:(AVAudioFormat *)format error:(NSError **)error {
    @try {
        [engine connect:from to:to format:format];
        return YES;
    } @catch (NSException *exception) {
        return refused(exception, error);
    }
}

+ (BOOL)start:(AVAudioEngine *)engine error:(NSError **)error {
    @try {
        [engine prepare];
        return [engine startAndReturnError:error];
    } @catch (NSException *exception) {
        return refused(exception, error);
    }
}

+ (BOOL)play:(AVAudioPlayerNode *)player error:(NSError **)error {
    @try {
        [player play];
        return YES;
    } @catch (NSException *exception) {
        return refused(exception, error);
    }
}

@end
