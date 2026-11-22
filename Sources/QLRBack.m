// SPDX-License-Identifier: MIT
#import "QLRBack.h"
#import "QLRSettings.h"

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <math.h>
#import <mach/mach_time.h>
#import <os/log.h>
#import <unistd.h>

// The private half of IOKit's event system: no frame in the SDK declares it, so
// the calls are found by name at run time and called through pointers. Nothing
// here links against IOKit, and nothing runs until a swipe is asked for.
typedef struct __IOHIDEvent *QLRIOHIDEventRef;
typedef struct __IOHIDEventSystemClient *QLRIOHIDEventSystemClientRef;

// The calls are typed out in full rather than through their header, so every
// argument has to sit where the real function reads it: a misplaced one puts a
// coordinate in the register another number is read from and the touch lands in
// nowhere, or not at all. IOFixed is a plain 32-bit integer, and boolean_t is a
// 32-bit one too, so neither is ever a double here.
typedef int32_t QLRIOFixed;

// A hand holds the finger: kIOHIDDigitizerTransducerTypeHand.
static const uint32_t QLRHandTransducer = 1;
// A finger's event mask carries the touch bit while it is down.
static const uint32_t QLRFingerTouchMask = 1 << 1;

static QLRIOHIDEventSystemClientRef sClient;
static BOOL sReady;

// A swipe is a fifth of a second of finger movement; running one into the next
// would leave two touches fighting over the same edge, so only one plays at a
// time and a swipe arriving mid-play is dropped.
static BOOL sPlaying;

// The swipe itself: 12 moves and a lift, roughly 18ms apart.
static const NSUInteger QLRSwipeSteps = 12;
static const NSTimeInterval QLRSwipeDuration = 0.24;

// IOHIDEventCreateDigitizerEvent(allocator, timeStamp, type, index, identity,
//     eventMask, buttonMask, x, y, z, tipPressure, barrelPressure, twist,
//     range, isAbsolute): the container a finger's event is hung in.
static QLRIOHIDEventRef (*sCreateHand)(CFAllocatorRef, uint64_t, uint32_t, uint32_t,
                                       uint32_t, uint32_t, uint32_t, QLRIOFixed,
                                       QLRIOFixed, QLRIOFixed, QLRIOFixed, QLRIOFixed,
                                       QLRIOFixed, QLRIOFixed, uint32_t);
// IOHIDEventCreateDigitizerFingerEvent(allocator, timeStamp, index, identity,
//     eventMask, isTouching, isPrimary, x, y, z, tipPressure, twist, range,
//     isAbsolute): one finger, down or lifting.
static QLRIOHIDEventRef (*sCreateFinger)(CFAllocatorRef, uint64_t, uint32_t, uint32_t,
                                         uint32_t, uint32_t, uint32_t, QLRIOFixed,
                                         QLRIOFixed, QLRIOFixed, QLRIOFixed, QLRIOFixed,
                                         QLRIOFixed, uint32_t);
static void (*sDispatch)(QLRIOHIDEventSystemClientRef, QLRIOHIDEventRef);
static void (*sAppend)(QLRIOHIDEventRef, QLRIOHIDEventRef, uint32_t);

static os_log_t QLRBackLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "radial.back");
    });
    return log;
}

static void *QLREventSymbol(const char *name) {
    void *symbol = dlsym(RTLD_DEFAULT, name);
    if (symbol != NULL) {
        return symbol;
    }
    static void *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
    });
    return handle != NULL ? dlsym(handle, name) : NULL;
}

static BOOL QLRPrepare(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *createClient = QLREventSymbol("IOHIDEventSystemClientCreateSimpleClient");
        sDispatch = (__typeof__(sDispatch))QLREventSymbol("IOHIDEventSystemClientDispatchEvent");
        sCreateHand = (__typeof__(sCreateHand))QLREventSymbol("IOHIDEventCreateDigitizerEvent");
        sCreateFinger = (__typeof__(sCreateFinger))QLREventSymbol("IOHIDEventCreateDigitizerFingerEvent");
        sAppend = (__typeof__(sAppend))QLREventSymbol("IOHIDEventAppendEvent");
        if (createClient == NULL || sDispatch == NULL || sCreateHand == NULL ||
            sCreateFinger == NULL || sAppend == NULL) {
            os_log_error(QLRBackLog(), "back: IOKit event calls are missing, no swipe");
            return;
        }
        QLRIOHIDEventSystemClientRef (*create)(CFAllocatorRef) =
            (__typeof__(create))createClient;
        sClient = create(kCFAllocatorDefault);
        if (sClient == NULL) {
            os_log_error(QLRBackLog(), "back: no event system client, no swipe");
            return;
        }
        sReady = YES;
        os_log(QLRBackLog(), "back: event system client ready");
    });
    return sReady;
}

BOOL QLRBackAvailable(void) {
    return QLRPrepare();
}

// Which unit the event system counts in. Points are assumed, which is how the
// touches the screen reports arrive; the other two stay reachable from the
// preference domain while the convention is still being pinned down on a device.
static NSInteger QLRCoordinateSpace(void) {
    CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("backSpace"),
                                                        (__bridge CFStringRef)QLRSettingsDomainString());
    NSInteger space = 0;
    if (value != NULL) {
        if (CFGetTypeID(value) == CFNumberGetTypeID()) {
            CFNumberGetValue((CFNumberRef)value, kCFNumberNSIntegerType, &space);
        }
        CFRelease(value);
    }
    return space;
}

static CGPoint QLRPointInSpace(CGPoint point, CGSize size, NSInteger space, CGFloat scale) {
    switch (space) {
        case 1:
            return CGPointMake(point.x * scale, point.y * scale);
        case 2:
            return CGPointMake(point.x / MAX(size.width, 1), point.y / MAX(size.height, 1));
        default:
            return point;
    }
}

static QLRIOFixed QLRFixed(CGFloat value) {
    return (QLRIOFixed)lrint(value);
}

// One finger at `point`: down and moving, or lifting. A lift carries no touch
// bit and repeats the last position, which is what tells the app underneath the
// finger has gone.
static void QLRSendFinger(CGPoint point, BOOL lifting) {
    uint64_t now = mach_absolute_time();
    QLRIOHIDEventRef hand = sCreateHand(kCFAllocatorDefault, now, QLRHandTransducer,
                                       0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1);
    QLRIOHIDEventRef finger = sCreateFinger(kCFAllocatorDefault, now, 0, 2,
                                            QLRFingerTouchMask, lifting ? 0 : 1, 1,
                                            QLRFixed(point.x), QLRFixed(point.y),
                                            0, 0, 0, 0, 1);
    if (hand != NULL && finger != NULL) {
        sAppend(hand, finger, 0);
        sDispatch(sClient, hand);
    }
    if (hand != NULL) {
        CFRelease(hand);
    }
    if (finger != NULL) {
        CFRelease(finger);
    }
}

static void QLRPlaySwipe(CGPoint start, CGPoint end, CGSize size) {
    NSInteger space = QLRCoordinateSpace();
    CGFloat scale = [UIScreen mainScreen].scale;
    CGPoint from = QLRPointInSpace(start, size, space, scale);
    CGPoint to = QLRPointInSpace(end, size, space, scale);
    os_log(QLRBackLog(), "back: swiping %{public}.1f,%{public}.1f -> %{public}.1f,%{public}.1f (space %ld, scale %{public}.1f)",
           from.x, from.y, to.x, to.y, (long)space, scale);

    NSTimeInterval step = QLRSwipeDuration / (NSTimeInterval)(QLRSwipeSteps + 1);
    for (NSUInteger i = 0; i <= QLRSwipeSteps; i++) {
        CGFloat t = (CGFloat)i / (CGFloat)(QLRSwipeSteps + 1);
        QLRSendFinger(CGPointMake(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t), NO);
        usleep((useconds_t)(step * 1000000.0));
    }
    // The lift has to land, or the app underneath is left holding a finger down
    // for good: it is sent twice, 40ms apart, where a repeat is harmless.
    QLRSendFinger(to, YES);
    usleep(40000);
    QLRSendFinger(to, YES);
    os_log(QLRBackLog(), "back: swipe played");
}

BOOL QLRBackPerform(CGPoint start, CGPoint end, CGSize size) {
    if (!QLRPrepare()) {
        return NO;
    }
    if (sPlaying) {
        os_log(QLRBackLog(), "back: swipe already playing, dropped");
        return YES;
    }
    sPlaying = YES;
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.moveon.radial.back", DISPATCH_QUEUE_SERIAL);
        dispatch_set_target_queue(queue, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    });
    dispatch_async(queue, ^{
        QLRPlaySwipe(start, end, size);
        sPlaying = NO;
    });
    return YES;
}