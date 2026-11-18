// SPDX-License-Identifier: MIT
#import "QLRPullOver.h"

#import <objc/message.h>
#import <os/log.h>

static os_log_t QLRPullOverLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "radial.pullover");
    });
    return log;
}

/// POXOpenOutcome, as PullOver's header declares it. The first value is the one
/// that means the app is really up in the panel.
static const NSInteger QLRPullOverOutcomeHostedVisible = 0;

static NSString *QLRPullOverOutcomeName(NSInteger outcome) {
    switch (outcome) {
        case 0: return @"hosted visible";
        case 1: return @"unavailable";
        case 2: return @"unsupported";
        case 3: return @"busy";
        case 4: return @"failed";
        case 5: return @"timed out";
        default: return @"unknown";
    }
}

/// The class, or Nil when this device has no PullOver with an external API.
/// Looked up once: a dylib does not come and go inside SpringBoard.
static Class QLRPullOverAPIClass(void) {
    static Class api;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class candidate = NSClassFromString(@"POXExternalAPI");
        if (candidate != Nil && [candidate respondsToSelector:@selector(openApplication:completion:)]) {
            api = candidate;
        }
    });
    return api;
}

BOOL QLRPullOverAvailable(void) {
    return QLRPullOverAPIClass() != Nil;
}

BOOL QLRPullOverOpenBundleID(NSString *bundleID, void (^completion)(BOOL hosted)) {
    Class api = QLRPullOverAPIClass();
    if (api == Nil) {
        return NO;
    }
    if (bundleID.length == 0) {
        return YES;
    }

    NSString *asked = [bundleID copy];
    void (^callback)(NSInteger) = ^(NSInteger outcome) {
        BOOL hosted = outcome == QLRPullOverOutcomeHostedVisible;
        os_log(QLRPullOverLog(), "pullover %{public}s -> %{public}s",
               asked.UTF8String, QLRPullOverOutcomeName(outcome).UTF8String);
        if (completion != nil) {
            completion(hosted);
        }
    };
    os_log(QLRPullOverLog(), "asking pullover to host %{public}s", asked.UTF8String);
    ((void (*)(id, SEL, NSString *, id))objc_msgSend)(api,
                                                     @selector(openApplication:completion:),
                                                     asked,
                                                     callback);
    return YES;
}
