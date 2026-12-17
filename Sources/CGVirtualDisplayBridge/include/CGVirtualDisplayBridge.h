#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// One virtual display logical mode specification.
/// When `hiDPI` is YES, `logicalWidth` / `logicalHeight` represent logical point dimensions
/// and macOS allocates a 2x backing buffer (bounded by `maxPixelsWide` x `maxPixelsHigh`).
@interface RSVirtualDisplayModeSpec : NSObject
@property (nonatomic, readonly) uint32_t logicalWidth;
@property (nonatomic, readonly) uint32_t logicalHeight;
@property (nonatomic, readonly) double refreshRate;

- (instancetype)initWithLogicalWidth:(uint32_t)logicalWidth
                       logicalHeight:(uint32_t)logicalHeight
                         refreshRate:(double)refreshRate;
@end

/// Safe runtime wrapper around macOS private `CGVirtualDisplay` classes.
/// Uses dynamic Objective-C class lookup so the binary links only against public frameworks.
@interface RSVirtualDisplayHandle : NSObject

@property (nonatomic, readonly) CGDirectDisplayID displayID;
@property (nonatomic, readonly) BOOL isActive;

/// Returns YES if all required `CGVirtualDisplay*` runtime classes exist on this macOS version.
+ (BOOL)isSupported;

/// Returns diagnostic info describing availability of each private class.
+ (NSDictionary<NSString *, NSNumber *> *)runtimeDiagnostics;

/// Creates and activates a virtual display with the specified backing bounds and initial modes.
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
                                error:(NSError * _Nullable * _Nullable)error;

/// Applies an updated list of logical modes and HiDPI setting to an active virtual display.
- (BOOL)applyHiDPI:(BOOL)hiDPI
             modes:(NSArray<RSVirtualDisplayModeSpec *> *)modes
             error:(NSError * _Nullable * _Nullable)error;

/// Releases the underlying `CGVirtualDisplay` object so macOS detaches the virtual monitor.
- (void)invalidate;

@end

NS_ASSUME_NONNULL_END
