// SPDX-License-Identifier: MIT
//
// TEMP DIAG — delete this file, and the substrate link in apelin/build-galaxy.sh,
// before the package ships.
//
// Records which path Galaxy really takes when its menu opens an app, so the next
// run names the failing step instead of guessing:
//   * +[UIAlertController setMessage:/setTitle:], with the stack that raised it;
//   * -[NSBundle localizedStringForKey:value:table:], for the GLX… keys;
//   * -[LSApplicationWorkspace launchApplicationWithIdentifier:suspended:], the
//     full-screen fallback;
//   * +[POXExternalAPI openApplication:completion:], in case Galaxy reaches the
//     PullOver X that is installed here by itself.
//
// Only Objective-C methods with a known signature are taken over. Symbol hooking
// with MSHookFunction is gone for good: GLXOpenApplicationInPullOver turned out
// to take a Swift object rather than a bundle id, and hooking it that way crashed
// SpringBoard in objc_storeStrong.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <execinfo.h>
#import <fcntl.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <stdarg.h>
#import <unistd.h>

#ifndef APELIN_PACKAGE_ID
#define APELIN_PACKAGE_ID "com.tsangbaby.galaxy"
#endif

#ifndef APELIN_BUILD_ID
#define APELIN_BUILD_ID "unset"
#endif

/// Kept apart from the bridge's trace file: that one is truncated by its own
/// constructor, which runs after this one, and would take these lines with it.
static NSString *const GXGDiagTracePath = @"/tmp/galaxy-diag.log";

static void GXGDiagTrace(const char *format, ...) {
    char line[1024];
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(line, sizeof(line), format, arguments);
    va_end(arguments);

    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "diag");
    });
    os_log(log, "%{public}s", line);

    static int descriptor = -2;
    if (descriptor == -2) {
        descriptor = open(GXGDiagTracePath.fileSystemRepresentation,
                          O_WRONLY | O_CREAT | O_APPEND, 0644);
    }
    if (descriptor >= 0) {
        dprintf(descriptor, "%s\n", line);
    }
}

/// Guards the hooks below against their own logging: writing a line touches
/// Foundation, which may well come back through the same methods.
static _Thread_local int GXGDiagInside = 0;

#pragma mark - Stacks

static void GXGDiagLogCaller(void) {
    void *frames[14];
    int count = backtrace(frames, 14);
    char images[900] = "";
    for (int i = 1; i < count; i++) {
        Dl_info info;
        if (dladdr(frames[i], &info) == 0 || info.dli_fname == NULL) {
            continue;
        }
        const char *base = strrchr(info.dli_fname, '/');
        base = base != NULL ? base + 1 : info.dli_fname;
        uintptr_t offset = (uintptr_t)frames[i] - (uintptr_t)info.dli_fbase;
        char piece[104];
        snprintf(piece, sizeof(piece), "%s+0x%lx ", base, (unsigned long)offset);
        if (strlen(images) + strlen(piece) >= sizeof(images)) {
            break;
        }
        strlcat(images, piece, sizeof(images));
    }
    GXGDiagTrace("  stack: %s", images);
}

#pragma mark - The alert and its localisation

static void (*GXGOriginalSetMessage)(id, SEL, NSString *);
static void GXGHookedSetMessage(id self, SEL _cmd, NSString *message) {
    if (!GXGDiagInside && message.length > 0) {
        GXGDiagInside = 1;
        GXGDiagTrace("alert message: %s", message.UTF8String);
        GXGDiagLogCaller();
        GXGDiagInside = 0;
    }
    GXGOriginalSetMessage(self, _cmd, message);
}

static void (*GXGOriginalSetTitle)(id, SEL, NSString *);
static void GXGHookedSetTitle(id self, SEL _cmd, NSString *title) {
    if (!GXGDiagInside && title.length > 0) {
        GXGDiagInside = 1;
        GXGDiagTrace("alert title: %s", title.UTF8String);
        GXGDiagLogCaller();
        GXGDiagInside = 0;
    }
    GXGOriginalSetTitle(self, _cmd, title);
}

static NSString *(*GXGOriginalLocalized)(id, SEL, NSString *, NSString *, NSString *);
static NSString *GXGHookedLocalized(id self, SEL _cmd, NSString *key, NSString *value, NSString *table) {
    if (!GXGDiagInside && [key isKindOfClass:[NSString class]] && [key hasPrefix:@"GLX"]) {
        NSString *result = GXGOriginalLocalized(self, _cmd, key, value, table);
        GXGDiagInside = 1;
        GXGDiagTrace("localized %s -> %s", key.UTF8String, result.UTF8String ?: "-");
        GXGDiagLogCaller();
        GXGDiagInside = 0;
        return result;
    }
    return GXGOriginalLocalized(self, _cmd, key, value, table);
}

#pragma mark - Plain launches, and who asks for them

static id (*GXGOriginalLaunch)(id, SEL, NSString *, BOOL);
static id GXGHookedLaunch(id self, SEL _cmd, NSString *bundleID, BOOL suspended) {
    if (!GXGDiagInside && [bundleID isKindOfClass:[NSString class]]) {
        GXGDiagInside = 1;
        GXGDiagTrace("launchApplicationWithIdentifier:%s suspended:%d", bundleID.UTF8String, suspended);
        GXGDiagLogCaller();
        GXGDiagInside = 0;
    }
    return GXGOriginalLaunch(self, _cmd, bundleID, suspended);
}

#pragma mark - PullOver X's real handover surface

/// The block PullOver X calls back with: one NSInteger outcome.
typedef void (^GXGOutcomeCompletion)(NSInteger outcome);

static void (*GXGOriginalOpenApplication)(id, SEL, NSString *, GXGOutcomeCompletion);
static void GXGHookedOpenApplication(id self, SEL _cmd, NSString *bundleID, GXGOutcomeCompletion completion) {
    if (!GXGDiagInside) {
        GXGDiagInside = 1;
        GXGDiagTrace("POXExternalAPI openApplication:%s",
                     [bundleID isKindOfClass:[NSString class]] ? bundleID.UTF8String : "-");
        GXGDiagLogCaller();
        GXGDiagInside = 0;
    }
    if (completion == nil) {
        GXGOriginalOpenApplication(self, _cmd, bundleID, nil);
        return;
    }
    GXGOutcomeCompletion wrapper = ^(NSInteger outcome) {
        GXGDiagTrace("openApplication completion outcome %ld", (long)outcome);
        completion(outcome);
    };
    GXGOriginalOpenApplication(self, _cmd, bundleID, wrapper);
}

#pragma mark - Install

static void GXGDiagSwizzle(Class cls, BOOL classMethod, SEL selector, IMP replacement, IMP *original) {
    if (cls == Nil) {
        GXGDiagTrace("no class for swizzle of %s", sel_getName(selector));
        return;
    }
    Method method = classMethod ? class_getClassMethod(cls, selector) : class_getInstanceMethod(cls, selector);
    if (method == NULL) {
        GXGDiagTrace("no %s%s on %s", classMethod ? "+" : "-", sel_getName(selector), class_getName(cls));
        return;
    }
    *original = method_setImplementation(method, replacement);
}

__attribute__((constructor)) static void GXGDiagInitialize(void) {
    int descriptor = open(GXGDiagTracePath.fileSystemRepresentation,
                          O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (descriptor >= 0) {
        close(descriptor);
    }
    GXGDiagTrace("diag loaded %s", APELIN_BUILD_ID);

    GXGDiagSwizzle([UIAlertController class], NO, @selector(setMessage:), (IMP)GXGHookedSetMessage,
                   (IMP *)&GXGOriginalSetMessage);
    GXGDiagSwizzle([UIAlertController class], NO, @selector(setTitle:), (IMP)GXGHookedSetTitle,
                   (IMP *)&GXGOriginalSetTitle);
    GXGDiagSwizzle([NSBundle class], NO, @selector(localizedStringForKey:value:table:),
                   (IMP)GXGHookedLocalized, (IMP *)&GXGOriginalLocalized);
    GXGDiagSwizzle(NSClassFromString(@"LSApplicationWorkspace"), NO,
                   @selector(launchApplicationWithIdentifier:suspended:), (IMP)GXGHookedLaunch,
                   (IMP *)&GXGOriginalLaunch);
    GXGDiagSwizzle(NSClassFromString(@"POXExternalAPI"), YES, @selector(openApplication:completion:),
                   (IMP)GXGHookedOpenApplication, (IMP *)&GXGOriginalOpenApplication);

    GXGDiagTrace("diag installed");
}