// Gives a CI Mac a 2x display (1120 x 700 points) and makes it the main one, for sharp screenshots.
// Uses private CoreGraphics classes: only for tests, never part of the app. Runs until it is stopped.
#import <AppKit/AppKit.h>

@interface CGVirtualDisplayDescriptor : NSObject
@property (retain) dispatch_queue_t queue;
@property (retain) NSString *name;
@property unsigned int maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property unsigned int hiDPI;
@property (retain) NSArray *modes;
@end
@interface CGVirtualDisplay : NSObject
@property (readonly) unsigned int displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

int main(void) {
    @autoreleasepool {
        CGDirectDisplayID old = CGMainDisplayID();
        CGVirtualDisplayDescriptor *d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        d.queue = dispatch_get_main_queue(); d.name = @"Retina";
        d.maxPixelsWide = 2240; d.maxPixelsHigh = 1400; d.sizeInMillimeters = CGSizeMake(300, 188);
        d.productID = 1; d.vendorID = 1; d.serialNum = 1;
        CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
        CGVirtualDisplaySettings *s = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        Class Mode = NSClassFromString(@"CGVirtualDisplayMode");
        s.hiDPI = 1;
        s.modes = @[[[Mode alloc] initWithWidth:2240 height:1400 refreshRate:60], [[Mode alloc] initWithWidth:1120 height:700 refreshRate:60]];
        printf("virtual display %u, settings %d\n", display.displayID, [display applySettings:s]);
        sleep(2);

        CGDisplayModeRef best = NULL;
        NSArray *modes = CFBridgingRelease(CGDisplayCopyAllDisplayModes(display.displayID, (__bridge CFDictionaryRef)@{(__bridge id)kCGDisplayShowDuplicateLowResolutionModes: @YES}));
        for (id m in modes) {
            CGDisplayModeRef mode = (__bridge CGDisplayModeRef)m;
            if (CGDisplayModeGetWidth(mode) == 1120 && CGDisplayModeGetPixelWidth(mode) == 2240) best = mode;
        }
        CGDisplayConfigRef config;
        CGBeginDisplayConfiguration(&config);
        if (best) CGConfigureDisplayWithDisplayMode(config, display.displayID, best, NULL);
        CGConfigureDisplayOrigin(config, display.displayID, 0, 0);
        CGConfigureDisplayOrigin(config, old, 1120, 0);
        printf("2x mode %s, main display error %d\n", best ? "found" : "missing", CGCompleteDisplayConfiguration(config, kCGConfigureForSession));
        fflush(stdout);
        CFRunLoopRun();
    }
}
