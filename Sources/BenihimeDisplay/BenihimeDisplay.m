#import "BenihimeDisplay.h"
#import <objc/runtime.h>
#import <IOKit/IOMessage.h>
#import <IOKit/pwr_mgt/IOPM.h>

BOOL BHIsLidMessage(uint32_t message) {
    return message == kIOPMMessageClamshellStateChange;
}

// Private Objective-C messages are confined to this file. Do not link class
// symbols from the private API: the rest of the app must run without them.
@protocol BHDescriptor <NSObject>
@property(strong, nonatomic) NSString *name;
@property(strong, nonatomic) dispatch_queue_t queue;
@property(nonatomic) unsigned int vendorID, productID, serialNum, serialNumber;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) CGPoint redPrimary, greenPrimary, bluePrimary, whitePoint;
@end

@protocol BHMode <NSObject>
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)rate;
@end

@protocol BHSettings <NSObject>
@property(nonatomic) unsigned int hiDPI;
@property(strong, nonatomic) NSArray *modes;
@end

@protocol BHDisplay <NSObject>
@property(nonatomic, readonly) unsigned int displayID;
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
@end

// Check the ABI as well as the selector name before sending private messages.
// Ignore the byte offsets in Objective-C's runtime method encodings.
static BOOL matches(Class cls, SEL selector, const char *result, NSArray<NSString *> *arguments) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method || method_getNumberOfArguments(method) != arguments.count + 2) return NO;
    char buffer[128];
    method_getReturnType(method, buffer, sizeof buffer);
    if (strcmp(buffer, result)) return NO;
    for (NSUInteger i = 0; i < arguments.count; i++) {
        method_getArgumentType(method, (unsigned int)i + 2, buffer, sizeof buffer);
        if (strcmp(buffer, arguments[i].UTF8String)) return NO;
    }
    return YES;
}

@implementation BHVirtualScreen {
    id<BHDisplay> _screen;
}

+ (BOOL)available {
    Class descriptor = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class mode = NSClassFromString(@"CGVirtualDisplayMode");
    Class settings = NSClassFromString(@"CGVirtualDisplaySettings");
    Class display = NSClassFromString(@"CGVirtualDisplay");
    if (!descriptor || !mode || !settings || !display) return NO;
    for (NSString *key in @[@"setVendorID:", @"setProductID:", @"setSerialNum:",
                             @"setMaxPixelsHigh:", @"setMaxPixelsWide:"]) {
        if (!matches(descriptor, NSSelectorFromString(key), "v", @[@"I"])) return NO;
    }
    for (NSString *key in @[@"setRedPrimary:", @"setGreenPrimary:", @"setBluePrimary:", @"setWhitePoint:"]) {
        if (!matches(descriptor, NSSelectorFromString(key), "v", @[@(@encode(CGPoint))])) return NO;
    }
    return matches(descriptor, @selector(setName:), "v", @[@"@"])
        && matches(descriptor, @selector(setQueue:), "v", @[@"@"])
        && matches(descriptor, @selector(setSizeInMillimeters:), "v", @[@(@encode(CGSize))])
        && matches(mode, @selector(initWithWidth:height:refreshRate:), "@", @[@"I", @"I", @"d"])
        && matches(settings, @selector(setHiDPI:), "v", @[@"I"])
        && matches(settings, @selector(setModes:), "v", @[@"@"])
        && matches(display, @selector(initWithDescriptor:), "@", @[@"@"])
        && matches(display, @selector(applySettings:), @encode(BOOL), @[@"@"])
        && matches(display, @selector(displayID), "I", @[]);
}

- (nullable instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height
                                 scale:(unsigned int)scale refreshRate:(double)rate {
    self = [super init];
    if (!self || !BHVirtualScreen.available || !width || !height || width > 4096 || height > 4096 ||
        (scale != 1 && scale != 2) || !(rate > 0 && rate <= 60)) {
        return nil;
    }
    @try {
        id<BHDescriptor> spec = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        spec.name = @"benihime";
        spec.queue = dispatch_get_main_queue();
        spec.vendorID = 0x4248;
        spec.productID = 0x0102;  // Do not reuse the old fixed-size mirror configuration.
        spec.serialNum = 1;
        if (matches([spec class], @selector(setSerialNumber:), "v", @[@"I"])) spec.serialNumber = 1;
        spec.maxPixelsWide = width * scale;
        spec.maxPixelsHigh = height * scale;
        spec.sizeInMillimeters = CGSizeMake(width * 25.4 / 110, height * 25.4 / 110);
        spec.whitePoint = CGPointMake(0.3127, 0.3290);
        spec.redPrimary = CGPointMake(0.64, 0.33);
        spec.greenPrimary = CGPointMake(0.30, 0.60);
        spec.bluePrimary = CGPointMake(0.15, 0.06);

        id<BHMode> mode = [(id<BHMode>)[NSClassFromString(@"CGVirtualDisplayMode") alloc]
                          initWithWidth:width height:height refreshRate:rate];
        id<BHSettings> settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        if (!spec || !mode || !settings) return nil;
        settings.hiDPI = scale == 2;
        settings.modes = @[mode];
        _screen = [(id<BHDisplay>)[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:spec];
        if (!_screen || ![_screen applySettings:settings]) return nil;
        _displayID = _screen.displayID;
        if (_displayID == kCGNullDirectDisplay) return nil;
        return self;
    } @catch (NSException *exception) {
        return nil;
    }
}
@end
