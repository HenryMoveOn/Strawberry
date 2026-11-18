// SPDX-License-Identifier: MIT
#import "QLRFrameRate.h"

#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <os/log.h>

#import "substrate.h"

static os_log_t QLRFrameRateLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "radial.host");
    });
    return log;
}

static CFStringRef QLRFrameRateKey(void) {
    static CFStringRef key;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        key = CFSTR("CADisableMinimumFrameDurationOnPhone");
    });
    return key;
}

static unsigned long QLRPlistAsks = 0;

static BOOL QLRKeyIsFrameRateKey(CFStringRef key) {
    return key != NULL && CFStringCompare(key, QLRFrameRateKey(), 0) == kCFCompareEqualTo;
}

/// Only SpringBoard's own bundle is answered for: another bundle's plist is
/// none of this tweak's business.
static BOOL QLRIsMainBundle(CFBundleRef bundle) {
    CFBundleRef main = CFBundleGetMainBundle();
    return main != NULL && bundle == main;
}

#pragma mark - CoreFoundation

static CFTypeRef (*QLROriginalBundleValue)(CFBundleRef, CFStringRef);

static CFTypeRef QLRHookedBundleValue(CFBundleRef bundle, CFStringRef key) {
    if (QLRKeyIsFrameRateKey(key) && QLRIsMainBundle(bundle)) {
        QLRPlistAsks += 1;
        return kCFBooleanTrue;
    }
    return QLROriginalBundleValue(bundle, key);
}

#pragma mark - Foundation

static id (*QLROriginalNSBundleValue)(id, SEL, NSString *);

static id QLRHookedNSBundleValue(id self, SEL _cmd, NSString *key) {
    if ([key isEqualToString:@"CADisableMinimumFrameDurationOnPhone"] &&
        [self isEqual:[NSBundle mainBundle]]) {
        QLRPlistAsks += 1;
        return @YES;
    }
    return QLROriginalNSBundleValue(self, _cmd, key);
}

#pragma mark - Entry points

void QLRFrameRatePrepare(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *symbol = dlsym(RTLD_DEFAULT, "CFBundleGetValueForInfoDictionaryKey");
        if (symbol != NULL) {
            MSHookFunction(symbol, (void *)QLRHookedBundleValue, (void **)&QLROriginalBundleValue);
        }
        Class bundle = objc_getClass("NSBundle");
        IMP original = NULL;
        if (bundle != Nil) {
            MSHookMessageEx(bundle,
                            @selector(objectForInfoDictionaryKey:),
                            (IMP)QLRHookedNSBundleValue,
                            &original);
            QLROriginalNSBundleValue = (id (*)(id, SEL, NSString *))original;
        }

        // QuartzCore had a switch for this on some systems; where it exists it
        // is the cheaper of the two, and the lookups above cost nothing.
        void (*setter)(BOOL) = (void (*)(BOOL))dlsym(RTLD_DEFAULT, "CAHighFramerateSetEnabled");
        if (setter != NULL) {
            setter(YES);
        }
        os_log(QLRFrameRateLog(),
               "frame: plist hooks CF %{public}s NSBundle %{public}s, high framerate switch %{public}s",
               symbol != NULL ? "on" : "off", bundle != Nil ? "on" : "off", setter != NULL ? "on" : "off");
    });
}

unsigned long QLRFrameRatePlistAsks(void) {
    return QLRPlistAsks;
}
