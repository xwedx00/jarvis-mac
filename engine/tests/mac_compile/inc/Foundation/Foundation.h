// Stand-in written by hand, only what the engine uses. For checking on Linux whether the code compiles; not Apple's header.
#pragma once
#include <objc/objc.h>
#include <objc/NSObject.h>
#include <stdint.h>
#include <stddef.h>
typedef unsigned long NSUInteger; typedef long NSInteger;
#define nullable _Nullable
@class NSString, NSError, NSDictionary, NSArray;
enum { NSUTF8StringEncoding = 4 };
@interface NSString : NSObject
+ (NSString *)stringWithUTF8String:(const char *)s;
+ (NSString *)stringWithFormat:(NSString *)f, ...;
+ (NSString *)stringWithContentsOfFile:(NSString *)p encoding:(NSUInteger)e error:(NSError * __autoreleasing *)err;
@property (readonly) const char * UTF8String;
@end
@interface NSConstantString : NSString
@end
@interface NSError : NSObject
@property (readonly) NSInteger code;
@property (readonly) NSString * localizedDescription;
@end
@interface NSURL : NSObject
+ (NSURL *)fileURLWithPath:(NSString *)p;
@end
@interface NSNumber : NSObject
+ (NSNumber *)numberWithInt:(int)v;
@end
@interface NSDictionary : NSObject
+ (NSDictionary *)dictionaryWithObjects:(const id __unsafe_unretained *)o forKeys:(const id __unsafe_unretained *)k count:(NSUInteger)c;
@end
@interface NSArray : NSObject
+ (NSArray *)arrayWithObjects:(const id __unsafe_unretained *)o count:(NSUInteger)c;
@end
@interface NSProcessInfo : NSObject
+ (NSProcessInfo *)processInfo;
@property (readonly) unsigned long long physicalMemory;
@end
