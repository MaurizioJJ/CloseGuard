// Adds a second (virtual) display while it runs. Uses private CoreGraphics classes: for tests only.
#import <Cocoa/Cocoa.h>
@interface NSObject (VD)
- (id)initWithWidth:(unsigned)w height:(unsigned)h refreshRate:(double)r;
- (id)initWithDescriptor:(id)d;
- (BOOL)applySettings:(id)s;
@end
int main(void) { @autoreleasepool {
    id d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    if (!d) { puts("no virtual display on this macOS"); return 1; }
    [d setValue:dispatch_get_main_queue() forKey:@"queue"];
    [d setValue:@"Test display" forKey:@"name"];
    [d setValue:@1920 forKey:@"maxPixelsWide"]; [d setValue:@1080 forKey:@"maxPixelsHigh"];
    [d setValue:[NSValue valueWithSize:NSMakeSize(480, 270)] forKey:@"sizeInMillimeters"];
    [d setValue:@1 forKey:@"productID"]; [d setValue:@1 forKey:@"vendorID"]; [d setValue:@1 forKey:@"serialNum"];
    id display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    id s = [NSClassFromString(@"CGVirtualDisplaySettings") new];
    [s setValue:@[[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:1920 height:1080 refreshRate:60]] forKey:@"modes"];
    printf("virtual display: %s\n", display && [display applySettings:s] ? "ok" : "failed"); fflush(stdout);
    [[NSRunLoop mainRunLoop] run];
} }
