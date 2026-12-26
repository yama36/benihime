#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// The IOPM message macro is not imported by Swift.
FOUNDATION_EXPORT BOOL BHIsLidMessage(uint32_t message);

/// Owning this object keeps one virtual display connected.
@interface BHVirtualScreen : NSObject
@property(class, nonatomic, readonly) BOOL available;
@property(nonatomic, readonly) CGDirectDisplayID displayID;
- (nullable instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height
                                 scale:(unsigned int)scale refreshRate:(double)rate;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
