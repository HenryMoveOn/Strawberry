// SPDX-License-Identifier: MIT
#import "QLRDiag.h"

#import <os/log.h>
#import <objc/message.h>

// Kept small on purpose: the last lines before the file is read are the ones
// that matter, and SpringBoard writes this every second.
static const NSUInteger QLRDiagLineLimit = 400;

static NSString *QLRDiagPath(void);

static os_log_t QLRDiagLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "radial.diag");
    });
    return log;
}

static NSString *QLRDiagRect(CGRect rect) {
    return [NSString stringWithFormat:@"%.0fx%.0f@%.0f,%.0f",
                                      rect.size.width, rect.size.height, rect.origin.x, rect.origin.y];
}

NSString *QLRDiagRectText(CGRect rect) {
    return QLRDiagRect(rect);
}

UIView *QLRDiagProbe(CGRect frame, NSString *text) {
    UILabel *label = [[UILabel alloc] initWithFrame:frame];
    label.text = text;
    label.textAlignment = NSTextAlignmentCenter;
    label.font = [UIFont monospacedDigitSystemFontOfSize:34 weight:UIFontWeightBold];
    label.textColor = [UIColor whiteColor];
    label.backgroundColor = [UIColor blackColor];
    label.userInteractionEnabled = NO;
    return label;
}

static const NSInteger QLRDiagProbeTag = 0x5A5A;

static BOOL QLRDiagProbeFileExists(void) {
    NSString *path = [QLRDiagPath() stringByReplacingOccurrencesOfString:@"qlr-diag.txt"
                                                              withString:@"qlr-probe"];
    return [[NSFileManager defaultManager] fileExistsAtPath:path];
}

BOOL QLRDiagProbeShown(void) {
    return QLRDiagProbeFileExists();
}

/// The five markers, by the side of the display space they sit on. Each one
/// names the place it was asked for, so a glance at the screen says which way
/// the drawing came out.
static NSArray<NSString *> *QLRDiagProbeNames(void) {
    return @[@"TOP", @"BOTTOM", @"LEFT", @"RIGHT", @"MIDDLE"];
}

static void QLRDiagRemoveProbes(UIView *container) {
    if (container == nil) {
        return;
    }
    NSMutableArray<UIView *> *doomed = [NSMutableArray array];
    for (UIView *subview in container.subviews) {
        if (subview.tag == QLRDiagProbeTag) {
            [doomed addObject:subview];
        }
    }
    for (UIView *view in doomed) {
        [view removeFromSuperview];
    }
}

void QLRDiagLayProbes(UIView *container, CGRect bounds) {
    if (container == nil) {
        return;
    }
    if (!QLRDiagProbeFileExists()) {
        QLRDiagRemoveProbes(container);
        return;
    }
    CGFloat w = bounds.size.width;
    CGFloat h = bounds.size.height;
    NSArray<NSArray<NSNumber *> *> *frames =
        @[@[@(w * 0.5 - 90.0), @(6.0), @(180.0), @(56.0)],
          @[@(w * 0.5 - 90.0), @(h - 62.0), @(180.0), @(56.0)],
          @[@(6.0), @(h * 0.5 - 28.0), @(150.0), @(56.0)],
          @[@(w - 156.0), @(h * 0.5 - 28.0), @(150.0), @(56.0)],
          @[@(w * 0.5 - 90.0), @(h * 0.5 - 28.0), @(180.0), @(56.0)]];

    NSMutableArray<UIView *> *markers = [NSMutableArray array];
    for (UIView *subview in container.subviews) {
        if (subview.tag == QLRDiagProbeTag) {
            [markers addObject:subview];
        }
    }
    if (markers.count != frames.count) {
        QLRDiagRemoveProbes(container);
        [markers removeAllObjects];
        for (NSString *name in QLRDiagProbeNames()) {
            UIView *marker = QLRDiagProbe(CGRectZero, name);
            marker.tag = QLRDiagProbeTag;
            [container addSubview:marker];
            [markers addObject:marker];
        }
    }
    for (NSUInteger index = 0; index < frames.count && index < markers.count; index++) {
        NSArray<NSNumber *> *numbers = frames[index];
        markers[index].transform = CGAffineTransformIdentity;
        markers[index].frame = CGRectMake(numbers[0].doubleValue, numbers[1].doubleValue,
                                          numbers[2].doubleValue, numbers[3].doubleValue);
    }
}

void QLRDiagLogProbes(UIView *container, UIView *window) {
    if (container == nil || window == nil || !QLRDiagProbeFileExists()) {
        return;
    }
    NSMutableString *text = [NSMutableString string];
    for (UIView *subview in container.subviews) {
        if (subview.tag != QLRDiagProbeTag) {
            continue;
        }
        CGPoint centre = CGPointMake(CGRectGetMidX(subview.bounds), CGRectGetMidY(subview.bounds));
        CGPoint inWindow = [subview convertPoint:centre toView:window];
        CGPoint inLayer = [subview.layer convertPoint:centre toLayer:window.layer];
        [text appendFormat:@"%@ in=%.0f,%.0f win=%.0f,%.0f layer=%.0f,%.0f | ",
                           [(UILabel *)subview text], centre.x, centre.y,
                           inWindow.x, inWindow.y, inLayer.x, inLayer.y];
    }
    QLRDiagRecord(@"probes", text);
}

static NSString *QLRDiagPath(void) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray<NSString *> *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory,
                                                                         NSUserDomainMask,
                                                                         YES);
        NSString *directory = caches.firstObject;
        if (directory.length == 0) {
            directory = @"/var/mobile/Library/Caches";
        }
        path = [directory stringByAppendingPathComponent:@"qlr-diag.txt"];
    });
    return path;
}

static NSString *QLRDiagClock(void) {
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"HH:mm:ss";
    });
    return [formatter stringFromDate:[NSDate date]];
}

/// Everything that claims to know which way up the display is, side by side.
static NSString *QLRDiagSignals(void) {
    UIScreen *screen = [UIScreen mainScreen];
    NSMutableString *text = [NSMutableString string];
    [text appendFormat:@"screen=%@ space=%@ native=%@",
                       QLRDiagRect(screen.bounds),
                       QLRDiagRect(screen.coordinateSpace.bounds),
                       QLRDiagRect(screen.nativeBounds)];

    UIWindowScene *scene = nil;
    for (UIScene *candidate in [UIApplication sharedApplication].connectedScenes) {
        if ([candidate isKindOfClass:[UIWindowScene class]]) {
            scene = (UIWindowScene *)candidate;
            break;
        }
    }
    if (scene != nil) {
        CGRect displayInScene = [screen.coordinateSpace convertRect:screen.coordinateSpace.bounds
                                                  toCoordinateSpace:scene.coordinateSpace];
        [text appendFormat:@" sbScene=%@ sbOri=%ld inScreen=%@ d2s=%@",
                           QLRDiagRect(scene.coordinateSpace.bounds),
                           (long)scene.interfaceOrientation,
                           QLRDiagRect([scene.coordinateSpace convertRect:scene.coordinateSpace.bounds
                                                       toCoordinateSpace:screen.coordinateSpace]),
                           QLRDiagRect(displayInScene)];
    } else {
        [text appendString:@" sbScene=none"];
    }

    // FrontBoard's own idea of the display, read defensively: a class that is
    // not there or a selector that does not exist simply leaves it out.
    Class observerClass = NSClassFromString(@"FBSOrientationObserver");
    if (observerClass != Nil) {
        id observer = ((id (*)(id, SEL))objc_msgSend)(((id (*)(id, SEL))objc_msgSend)((id)observerClass,
                                                                                      @selector(alloc)),
                                                     @selector(init));
        SEL active = NSSelectorFromString(@"activeOrientation");
        if ([observer respondsToSelector:active]) {
            [text appendFormat:@" fbs=%lld",
                               ((long long (*)(id, SEL))objc_msgSend)(observer, active)];
        } else {
            [text appendString:@" fbs=no-sel"];
        }
    } else {
        [text appendString:@" fbs=none"];
    }

    [text appendFormat:@" dev=%ld", (long)[UIDevice currentDevice].orientation];
    return text;
}

void QLRDiagRecord(NSString *event, NSString *detail) {
    NSString *body = [NSString stringWithFormat:@"%@ %@ | %@ | %@",
                                                QLRDiagClock(), event, detail, QLRDiagSignals()];
    os_log(QLRDiagLog(), "%{public}s", body.UTF8String);

    static NSMutableArray<NSString *> *lines;
    static NSString *lastShape;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lines = [NSMutableArray array];
        // Without this the device reports neither a tilt nor a shake.
        [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];
    });
    // The tick fires every second and mostly repeats itself; a line that differs
    // from the one before only in its clock is dropped, so a gesture minutes ago
    // survives the next read.
    NSString *shape = [body substringFromIndex:9];
    if ([shape isEqualToString:lastShape]) {
        return;
    }
    lastShape = shape;
    [lines addObject:body];
    if (lines.count > QLRDiagLineLimit) {
        [lines removeObjectsInRange:NSMakeRange(0, lines.count - QLRDiagLineLimit)];
    }
    NSString *text = [[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
    NSError *error = nil;
    if (![text writeToFile:QLRDiagPath() atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        os_log(QLRDiagLog(), "write failed: %{public}s", error.localizedDescription.UTF8String);
    }
}
