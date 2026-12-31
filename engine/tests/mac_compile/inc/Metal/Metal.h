// Stand-in written by hand, only what the engine uses. For checking on Linux whether the code compiles; not Apple's header.
#pragma once
#import <Foundation/Foundation.h>
typedef struct { NSUInteger width, height, depth; } MTLSize;
static inline MTLSize MTLSizeMake(NSUInteger w, NSUInteger h, NSUInteger d) { MTLSize s = {w, h, d}; return s; }
typedef NSUInteger MTLResourceOptions;
enum { MTLResourceStorageModeShared = 0, MTLResourceStorageModePrivate = 32, MTLResourceCPUCacheModeWriteCombined = 1, MTLResourceHazardTrackingModeUntracked = 256 };
enum MTLBarrierScope : NSUInteger { MTLBarrierScopeBuffers = 1 };
enum MTLDispatchType : NSUInteger { MTLDispatchTypeSerial, MTLDispatchTypeConcurrent };
enum MTLDataType : NSUInteger { MTLDataTypeShort = 37, MTLDataTypeBool = 53, MTLDataTypeInt = 29, MTLDataTypeFloat = 3 };
enum MTLIOPriority : NSInteger { MTLIOPriorityHigh = 0 }; enum MTLIOCommandQueueType : NSInteger { MTLIOCommandQueueTypeConcurrent = 0 };
enum MTLIOStatus : NSInteger { MTLIOStatusPending, MTLIOStatusCancelled, MTLIOStatusError, MTLIOStatusComplete };
@protocol MTLDevice, MTLBuffer, MTLCommandBuffer, MTLFunction, MTLLibrary, MTLComputePipelineState, MTLIOCommandQueue, MTLIOFileHandle, MTLSharedEvent, MTLCommandQueue;
@protocol MTLEvent <NSObject> @end
@protocol MTLSharedEvent <MTLEvent>
@property (readwrite) uint64_t signaledValue;
- (BOOL)waitUntilSignaledValue:(uint64_t)value timeoutMS:(uint64_t)milliseconds __attribute__((availability(macos, introduced=12.0)));
@end
@protocol MTLBuffer <NSObject>
@property (readonly) NSUInteger length;
- (void *)contents;
@end
@protocol MTLFunction <NSObject> @end
@protocol MTLComputePipelineState <NSObject> @property (readonly) NSUInteger maxTotalThreadsPerThreadgroup; @end
@interface MTLCompileOptions : NSObject
@property BOOL fastMathEnabled; @property (copy) NSDictionary * preprocessorMacros;
@end
@interface MTLFunctionConstantValues : NSObject
- (void)setConstantValue:(const void *)v type:(MTLDataType)t atIndex:(NSUInteger)i;
@end
@protocol MTLLibrary <NSObject>
- (id<MTLFunction>)newFunctionWithName:(NSString *)n;
- (id<MTLFunction>)newFunctionWithName:(NSString *)n constantValues:(MTLFunctionConstantValues *)c error:(NSError * __autoreleasing *)e;
@end
@protocol MTLCommandEncoder <NSObject> - (void)endEncoding; @end
@protocol MTLComputeCommandEncoder <MTLCommandEncoder>
- (void)setComputePipelineState:(id<MTLComputePipelineState>)p;
- (void)setBytes:(const void *)b length:(NSUInteger)l atIndex:(NSUInteger)i;
- (void)setBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o atIndex:(NSUInteger)i;
- (void)setThreadgroupMemoryLength:(NSUInteger)l atIndex:(NSUInteger)i;
- (void)dispatchThreadgroups:(MTLSize)g threadsPerThreadgroup:(MTLSize)t;
- (void)dispatchThreads:(MTLSize)g threadsPerThreadgroup:(MTLSize)t;
- (void)memoryBarrierWithScope:(MTLBarrierScope)s;
@end
@protocol MTLBlitCommandEncoder <MTLCommandEncoder>
- (void)copyFromBuffer:(id<MTLBuffer>)a sourceOffset:(NSUInteger)o toBuffer:(id<MTLBuffer>)b destinationOffset:(NSUInteger)p size:(NSUInteger)s;
@end
@protocol MTLCommandBuffer <NSObject>
- (id<MTLComputeCommandEncoder>)computeCommandEncoder;
- (id<MTLComputeCommandEncoder>)computeCommandEncoderWithDispatchType:(MTLDispatchType)t;
- (id<MTLBlitCommandEncoder>)blitCommandEncoder;
- (void)commit; - (void)waitUntilCompleted; - (void)addCompletedHandler:(void (^)(id<MTLCommandBuffer>))h;
- (void)encodeSignalEvent:(id<MTLEvent>)e value:(uint64_t)v;
- (void)encodeWaitForEvent:(id<MTLEvent>)e value:(uint64_t)v;
@property (readonly) double GPUStartTime; @property (readonly) double GPUEndTime; @property (readonly) NSError * error; @property (readonly) NSInteger status;
@end
@protocol MTLCommandQueue <NSObject> - (id<MTLCommandBuffer>)commandBuffer; @end
@protocol MTLIOFileHandle <NSObject> @end
@protocol MTLIOCommandBuffer <NSObject>
- (void)loadBuffer:(id<MTLBuffer>)b offset:(NSUInteger)o size:(NSUInteger)s sourceHandle:(id<MTLIOFileHandle>)h sourceHandleOffset:(NSUInteger)f;
- (void)commit; - (void)waitUntilCompleted; - (void)signalEvent:(id<MTLSharedEvent>)e value:(uint64_t)v; @property (readonly) MTLIOStatus status;
@end
@protocol MTLIOCommandQueue <NSObject> - (id<MTLIOCommandBuffer>)commandBuffer; @end
@interface MTLIOCommandQueueDescriptor : NSObject
@property MTLIOCommandQueueType type; @property MTLIOPriority priority;
@end
@protocol MTLDevice <NSObject>
- (id<MTLCommandQueue>)newCommandQueue; - (id<MTLSharedEvent>)newSharedEvent;
- (id<MTLBuffer>)newBufferWithLength:(NSUInteger)l options:(MTLResourceOptions)o;
- (id<MTLBuffer>)newBufferWithBytesNoCopy:(void *)p length:(NSUInteger)l options:(MTLResourceOptions)o deallocator:(void (^)(void *, NSUInteger))d;
- (id<MTLLibrary>)newLibraryWithSource:(NSString *)s options:(MTLCompileOptions *)o error:(NSError * __autoreleasing *)e;
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)f error:(NSError * __autoreleasing *)e;
- (id<MTLIOCommandQueue>)newIOCommandQueueWithDescriptor:(MTLIOCommandQueueDescriptor *)d error:(NSError * __autoreleasing *)e;
- (id<MTLIOFileHandle>)newIOFileHandleWithURL:(NSURL *)u error:(NSError * __autoreleasing *)e;
@property (readonly) NSUInteger currentAllocatedSize; @property (readonly) unsigned long long recommendedMaxWorkingSetSize; @property (readonly) NSString * name;
@end
enum { MTLCommandBufferStatusError = 5 };
extern "C" id<MTLDevice> MTLCreateSystemDefaultDevice(void);
