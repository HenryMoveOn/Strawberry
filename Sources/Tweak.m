// SPDX-License-Identifier: MIT
//
// The dylib's entry point: log the load marker, then start the host once
// SpringBoard is up. Nothing here blocks the main thread.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <os/log.h>

#import "substrate.h"
#import "QLRFrameRate.h"
#import "QLRHost.h"

static os_log_t QLRLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "radial");
    });
    return log;
}

static void (*QLROriginalApplicationDidFinishLaunching)(id, SEL, id);

static void QLRHookedApplicationDidFinishLaunching(id self, SEL _cmd, id application) {
    if (QLROriginalApplicationDidFinishLaunching != NULL) {
        QLROriginalApplicationDidFinishLaunching(self, _cmd, application);
    }
    [[QLRHost sharedHost] start];
}

__attribute__((constructor)) static void QLRTweakInitialize(void) {
    os_log(QLRLog(), "ApelinLoaded %{public}s", APELIN_BUILD_ID);

    // Before SpringBoard asks anything about itself: the frame-rate key is read
    // once, early, and then cached.
    QLRFrameRatePrepare();

    Class springboard = objc_getClass("SpringBoard");
    if (springboard == Nil) {
        os_log(QLRLog(), "SpringBoard class not found");
        return;
    }
    MSHookMessageEx(springboard,
                    @selector(applicationDidFinishLaunching:),
                    (IMP)QLRHookedApplicationDidFinishLaunching,
                    (IMP *)&QLROriginalApplicationDidFinishLaunching);

    // The host polls for a window scene, so starting it now is enough even
    // when this load happens before the launch callback.
    dispatch_async(dispatch_get_main_queue(), ^{
        [[QLRHost sharedHost] start];
    });
}
