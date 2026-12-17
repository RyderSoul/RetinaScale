#import "CGVirtualDisplayBridge.h"
#import <objc/runtime.h>

static NSString * const RSBridgeErrorDomain = @"app.retinascaler.virtualdisplay";

@protocol RSPrivateCGVirtualDisplayMode <NSObject>
@optional
- (nullable instancetype)initWithWidth:(uint32_t)width
                                height:(uint32_t)height
                           refreshRate:(double)refreshRate;
@end

@protocol RSPrivateCGVirtualDisplayDescriptor <NSObject>
@optional
- (void)setName:(NSString *)name;
- (void)setVendorID:(uint32_t)vendorID;
- (void)setProductID:(uint32_t)productID;
- (void)setSerialNum:(uint32_t)serialNum;
- (void)setSerialNumber:(uint32_t)serialNumber;
- (void)setMaxPixelsWide:(uint32_t)maxPixelsWide;
- (void)setMaxPixelsHigh:(uint32_t)maxPixelsHigh;
- (void)setSizeInMillimeters:(CGSize)sizeInMillimeters;
- (void)setQueue:(dispatch_queue_t)queue;
- (void)setDispatchQueue:(dispatch_queue_t)queue;
- (void)setRedPrimary:(CGPoint)redPrimary;
- (void)setGreenPrimary:(CGPoint)greenPrimary;
- (void)setBluePrimary:(CGPoint)bluePrimary;
- (void)setWhitePoint:(CGPoint)whitePoint;
- (void)setTerminationHandler:(void (^)(id _Nullable display, id _Nullable errorOrInfo))terminationHandler;
@end

@protocol RSPrivateCGVirtualDisplaySettings <NSObject>
@optional
- (void)setHiDPI:(uint32_t)hiDPI;
- (void)setModes:(NSArray *)modes;
@end

@protocol RSPrivateCGVirtualDisplay <NSObject>
@optional
- (nullable instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
- (CGDirectDisplayID)displayID;
@end

@implementation RSVirtualDisplayModeSpec

- (instancetype)initWithLogicalWidth:(uint32_t)logicalWidth
                       logicalHeight:(uint32_t)logicalHeight
                         refreshRate:(double)refreshRate {
    self = [super init];
    if (self) {
        _logicalWidth = logicalWidth;
        _logicalHeight = logicalHeight;
        _refreshRate = refreshRate;
    }
    return self;
}

@end

@interface RSVirtualDisplayHandle ()
@property (nonatomic, strong, nullable) id virtualDisplay;
@property (nonatomic, strong, nullable) dispatch_queue_t displayQueue;
@property (nonatomic, readwrite) CGDirectDisplayID displayID;
@property (nonatomic, readwrite) BOOL isActive;
@end

@implementation RSVirtualDisplayHandle

+ (BOOL)isSupported {
    return NSClassFromString(@"CGVirtualDisplay") != Nil
        && NSClassFromString(@"CGVirtualDisplayDescriptor") != Nil
        && NSClassFromString(@"CGVirtualDisplaySettings") != Nil
        && NSClassFromString(@"CGVirtualDisplayMode") != Nil;
}

+ (NSDictionary<NSString *, NSNumber *> *)runtimeDiagnostics {
    return @{
        @"CGVirtualDisplay": @(NSClassFromString(@"CGVirtualDisplay") != Nil),
        @"CGVirtualDisplayDescriptor": @(NSClassFromString(@"CGVirtualDisplayDescriptor") != Nil),
        @"CGVirtualDisplaySettings": @(NSClassFromString(@"CGVirtualDisplaySettings") != Nil),
        @"CGVirtualDisplayMode": @(NSClassFromString(@"CGVirtualDisplayMode") != Nil)
    };
}

+ (NSError *)bridgeErrorWithCode:(NSInteger)code message:(NSString *)message {
    return [NSError errorWithDomain:RSBridgeErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"Virtual display error"}];
}

- (nullable NSArray *)buildCGModesFromSpecs:(NSArray<RSVirtualDisplayModeSpec *> *)specs
                                      error:(NSError * _Nullable * _Nullable)error {
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (!modeClass) {
        if (error) {
            *error = [RSVirtualDisplayHandle bridgeErrorWithCode:1 message:@"CGVirtualDisplayMode class is unavailable"];
        }
        return nil;
    }

    NSMutableArray *cgModes = [NSMutableArray arrayWithCapacity:specs.count];
    for (RSVirtualDisplayModeSpec *spec in specs) {
        if (spec.logicalWidth == 0 || spec.logicalHeight == 0 || spec.refreshRate <= 0.0) {
            continue;
        }
        id alloced = [modeClass alloc];
        if (![alloced respondsToSelector:@selector(initWithWidth:height:refreshRate:)]) {
            if (error) {
                *error = [RSVirtualDisplayHandle bridgeErrorWithCode:2 message:@"CGVirtualDisplayMode does not respond to initWithWidth:height:refreshRate:"];
            }
            return nil;
        }
        id mode = [(id<RSPrivateCGVirtualDisplayMode>)alloced initWithWidth:spec.logicalWidth
                                                                    height:spec.logicalHeight
                                                               refreshRate:spec.refreshRate];
        if (mode) {
            [cgModes addObject:mode];
        }
    }

    if (cgModes.count == 0) {
        if (error) {
            *error = [RSVirtualDisplayHandle bridgeErrorWithCode:3 message:@"No valid CGVirtualDisplayMode objects could be constructed"];
        }
        return nil;
    }

    return [cgModes copy];
}

- (nullable instancetype)initWithName:(NSString *)name
                             vendorID:(uint32_t)vendorID
                            productID:(uint32_t)productID
                         serialNumber:(uint32_t)serialNumber
                        maxPixelsWide:(uint32_t)maxPixelsWide
                        maxPixelsHigh:(uint32_t)maxPixelsHigh
                    sizeInMillimeters:(CGSize)sizeInMillimeters
                                hiDPI:(BOOL)hiDPI
                                modes:(NSArray<RSVirtualDisplayModeSpec *> *)modes
                   terminationHandler:(void (^ _Nullable)(void))terminationHandler
                                error:(NSError * _Nullable * _Nullable)error {
    self = [super init];
    if (!self) {
        return nil;
    }

    if (![RSVirtualDisplayHandle isSupported]) {
        if (error) {
            *error = [RSVirtualDisplayHandle bridgeErrorWithCode:1 message:@"Required CGVirtualDisplay runtime classes are not available on this macOS version"];
        }
        return nil;
    }

    if (maxPixelsWide == 0 || maxPixelsHigh == 0 || modes.count == 0) {
        if (error) {
            *error = [RSVirtualDisplayHandle bridgeErrorWithCode:4 message:@"Invalid virtual display dimensions or empty mode list"];
        }
        return nil;
    }

    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");

    id<RSPrivateCGVirtualDisplayDescriptor> descriptor = [[descriptorClass alloc] init];
    if (!descriptor) {
        if (error) {
            *error = [RSVirtualDisplayHandle bridgeErrorWithCode:5 message:@"Failed to allocate CGVirtualDisplayDescriptor"];
        }
        return nil;
    }

    _displayQueue = dispatch_queue_create("app.retinascaler.virtualdisplay", DISPATCH_QUEUE_SERIAL);

    NSString *effectiveName = name.length > 0 ? name : @"RetinaScale Virtual HiDPI";
    if ([descriptor respondsToSelector:@selector(setName:)]) {
        [descriptor setName:effectiveName];
    }
    if ([descriptor respondsToSelector:@selector(setVendorID:)]) {
        [descriptor setVendorID:vendorID];
    }
    if ([descriptor respondsToSelector:@selector(setProductID:)]) {
        [descriptor setProductID:productID];
    }
    if ([descriptor respondsToSelector:@selector(setSerialNum:)]) {
        [descriptor setSerialNum:serialNumber];
    }
    if ([descriptor respondsToSelector:@selector(setSerialNumber:)]) {
        [descriptor setSerialNumber:serialNumber];
    }
    if ([descriptor respondsToSelector:@selector(setMaxPixelsWide:)]) {
        [descriptor setMaxPixelsWide:maxPixelsWide];
    }
    if ([descriptor respondsToSelector:@selector(setMaxPixelsHigh:)]) {
        [descriptor setMaxPixelsHigh:maxPixelsHigh];
    }

    CGSize effectiveSize = (sizeInMillimeters.width > 1.0 && sizeInMillimeters.height > 1.0)
        ? sizeInMillimeters
        : CGSizeMake(597.0, 336.0);
    if ([descriptor respondsToSelector:@selector(setSizeInMillimeters:)]) {
        [descriptor setSizeInMillimeters:effectiveSize];
    }

    if ([descriptor respondsToSelector:@selector(setQueue:)]) {
        [descriptor setQueue:_displayQueue];
    } else if ([descriptor respondsToSelector:@selector(setDispatchQueue:)]) {
        [descriptor setDispatchQueue:_displayQueue];
    }

    // Standard sRGB primaries and D65 white point.
    if ([descriptor respondsToSelector:@selector(setRedPrimary:)]) {
        [descriptor setRedPrimary:CGPointMake(0.64, 0.33)];
    }
    if ([descriptor respondsToSelector:@selector(setGreenPrimary:)]) {
        [descriptor setGreenPrimary:CGPointMake(0.30, 0.60)];
    }
    if ([descriptor respondsToSelector:@selector(setBluePrimary:)]) {
        [descriptor setBluePrimary:CGPointMake(0.15, 0.06)];
    }
    if ([descriptor respondsToSelector:@selector(setWhitePoint:)]) {
        [descriptor setWhitePoint:CGPointMake(0.3127, 0.3290)];
    }

    __weak typeof(self) weakSelf = self;
    void (^copiedHandler)(void) = [terminationHandler copy];
    if ([descriptor respondsToSelector:@selector(setTerminationHandler:)]) {
        [descriptor setTerminationHandler:^(id _Nullable _display, id _Nullable _info) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf) {
                @synchronized (strongSelf) {
                    strongSelf->_isActive = NO;
                    strongSelf->_displayID = kCGNullDirectDisplay;
                    strongSelf->_virtualDisplay = nil;
                }
            }
            if (copiedHandler) {
                copiedHandler();
            }
        }];
    }

    id allocedDisplay = [displayClass alloc];
    if (![allocedDisplay respondsToSelector:@selector(initWithDescriptor:)]) {
        if (error) {
            *error = [RSVirtualDisplayHandle bridgeErrorWithCode:6 message:@"CGVirtualDisplay does not respond to initWithDescriptor:"];
        }
        return nil;
    }

    id<RSPrivateCGVirtualDisplay> virtualDisplay = [(id<RSPrivateCGVirtualDisplay>)allocedDisplay initWithDescriptor:descriptor];
    if (!virtualDisplay) {
        if (error) {
            *error = [RSVirtualDisplayHandle bridgeErrorWithCode:7 message:@"CGVirtualDisplay initWithDescriptor: returned nil"];
        }
        return nil;
    }

    CGDirectDisplayID createdID = kCGNullDirectDisplay;
    if ([virtualDisplay respondsToSelector:@selector(displayID)]) {
        createdID = [virtualDisplay displayID];
    }
    if (createdID == kCGNullDirectDisplay) {
        if (error) {
            *error = [RSVirtualDisplayHandle bridgeErrorWithCode:8 message:@"Created CGVirtualDisplay reported kCGNullDirectDisplay"];
        }
        return nil;
    }

    _virtualDisplay = virtualDisplay;
    _displayID = createdID;
    _isActive = YES;

    if (![self applyHiDPI:hiDPI modes:modes error:error]) {
        [self invalidate];
        return nil;
    }

    return self;
}

- (BOOL)applyHiDPI:(BOOL)hiDPI
             modes:(NSArray<RSVirtualDisplayModeSpec *> *)modes
             error:(NSError * _Nullable * _Nullable)error {
    @synchronized (self) {
        if (!_virtualDisplay || !_isActive) {
            if (error) {
                *error = [RSVirtualDisplayHandle bridgeErrorWithCode:9 message:@"Virtual display is not active"];
            }
            return NO;
        }

        Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
        if (!settingsClass) {
            if (error) {
                *error = [RSVirtualDisplayHandle bridgeErrorWithCode:1 message:@"CGVirtualDisplaySettings class is unavailable"];
            }
            return NO;
        }

        NSArray *cgModes = [self buildCGModesFromSpecs:modes error:error];
        if (!cgModes) {
            return NO;
        }

        id<RSPrivateCGVirtualDisplaySettings> settings = [[settingsClass alloc] init];
        if (!settings) {
            if (error) {
                *error = [RSVirtualDisplayHandle bridgeErrorWithCode:10 message:@"Failed to allocate CGVirtualDisplaySettings"];
            }
            return NO;
        }

        if ([settings respondsToSelector:@selector(setHiDPI:)]) {
            [settings setHiDPI:(hiDPI ? 1u : 0u)];
        }
        if ([settings respondsToSelector:@selector(setModes:)]) {
            [settings setModes:cgModes];
        }

        id<RSPrivateCGVirtualDisplay> display = _virtualDisplay;
        if (![display respondsToSelector:@selector(applySettings:)]) {
            if (error) {
                *error = [RSVirtualDisplayHandle bridgeErrorWithCode:11 message:@"CGVirtualDisplay does not respond to applySettings:"];
            }
            return NO;
        }

        BOOL applied = [display applySettings:settings];
        if (!applied && error) {
            *error = [RSVirtualDisplayHandle bridgeErrorWithCode:12 message:@"CGVirtualDisplay applySettings: returned NO"];
        }
        return applied;
    }
}

- (void)invalidate {
    @synchronized (self) {
        _isActive = NO;
        _displayID = kCGNullDirectDisplay;
        _virtualDisplay = nil;
    }
}

- (void)dealloc {
    _isActive = NO;
    _displayID = kCGNullDirectDisplay;
    _virtualDisplay = nil;
}

@end
