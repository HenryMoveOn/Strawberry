// SPDX-License-Identifier: MIT
//
// Galaxy 0.7 companion dylib.
//
// Galaxy's “Open with PullOver X” looks for a modern PullOver X: a
// POSwiftObjCRuntimeBridge class with
// +openTemporaryNativeAppWithBundleId:completion:, plus a few POApplicationHelper
// mirrors it reads for the state of the handover. The PullOver X installed on
// this device (1.7) publishes only POXExternalAPI, so Galaxy finds nothing, says
// PullOver X is unavailable, and opens the app full screen instead.
//
// This dylib puts that missing surface in place, implemented on top of what
// PullOver X 1.7 really offers, so the handover goes to the panel:
//   * POSwiftObjCRuntimeBridge +openTemporaryNativeAppWithBundleId:completion:
//     forwards to POXExternalAPI +openApplication:completion: and answers
//     Galaxy's completion block with the outcome.
//   * The POApplicationHelper mirrors Galaxy reads track the same handover, so
//     what it polls describes the handover that is really happening.
//
// Load order does not matter: Galaxy reads the surface when it opens an app, not
// when SpringBoard starts.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <fcntl.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <stdarg.h>
#import <unistd.h>

#ifndef APELIN_BUILD_ID
#define APELIN_BUILD_ID "unset"
#endif

#ifndef APELIN_PACKAGE_ID
#define APELIN_PACKAGE_ID "com.tsangbaby.galaxy"
#endif

static os_log_t GXGLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "pullover");
    });
    return log;
}

// TEMP DIAG: one line goes to the system log and to a file as well, so the run
// can be read afterwards — iOS keeps no log history. Drop the file half, and
// this function with it, before the package ships.
static NSString *const GXGTracePath = @"/tmp/galaxy-pullover.log";

static void GXGTrace(const char *format, ...) {
    char line[2048];
    va_list arguments;
    va_start(arguments, format);
    vsnprintf(line, sizeof(line), format, arguments);
    va_end(arguments);

    os_log(GXGLog(), "%{public}s", line);

    static int descriptor = -2;
    if (descriptor == -2) {
        descriptor = open(GXGTracePath.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    }
    if (descriptor >= 0) {
        dprintf(descriptor, "%s\n", line);
    }
}

/// Starts the trace file afresh at every load, so it only ever holds this run.
static void GXGTraceReset(void) {
    int descriptor = open(GXGTracePath.fileSystemRepresentation,
                          O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (descriptor >= 0) {
        close(descriptor);
    }
}

/// POXOpenOutcome, as PullOver's own header declares it: only the first value
/// means the app is really up in the panel.
static const NSInteger GXGOutcomeHostedVisible = 0;

static NSString *GXGOutcomeName(NSInteger outcome) {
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

static NSString *GXGText(NSString *text) {
    return text.length > 0 ? text : @"(none)";
}

#pragma mark - The handover this dylib is carrying out

/// The bundle Galaxy asked PullOver X to host, and whether the panel took it.
/// Read from the POApplicationHelper mirrors below, which Galaxy polls while it
/// waits, so both sides see the same one handover.
static NSString *GXGTargetBundleID;
static BOOL GXGTargetHosted;
static unsigned long long GXGGeneration;

static NSObject *GXGStateLock(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lock = [[NSObject alloc] init];
    });
    return lock;
}

static void GXGBeginHandover(NSString *bundleID) {
    @synchronized(GXGStateLock()) {
        GXGTargetBundleID = [bundleID copy];
        GXGTargetHosted = NO;
        GXGGeneration += 1;
    }
    GXGTrace("handover begins for %s", GXGText(bundleID).UTF8String);
}

static void GXGFinishHandover(BOOL hosted) {
    @synchronized(GXGStateLock()) {
        GXGTargetHosted = hosted;
        GXGGeneration += 1;
    }
}

static BOOL GXGIsHosted(void) {
    @synchronized(GXGStateLock()) {
        return GXGTargetHosted;
    }
}

static NSString *GXGActiveBundleID(void) {
    @synchronized(GXGStateLock()) {
        return GXGTargetBundleID;
    }
}

static unsigned long long GXGCurrentGeneration(void) {
    @synchronized(GXGStateLock()) {
        return GXGGeneration;
    }
}

#pragma mark - Reaching the PullOver X that is installed

/// POXExternalAPI, the external API PullOver X 1.7 does publish. Looked up on
/// every handover rather than once: a real new PullOver may load after this one.
static Class GXGPullOverAPIClass(void) {
    Class candidate = NSClassFromString(@"POXExternalAPI");
    if (candidate != Nil && [candidate respondsToSelector:@selector(openApplication:completion:)]) {
        return candidate;
    }
    return Nil;
}

#pragma mark - Answering Galaxy's completion block

typedef struct {
    void *isa;
    int32_t flags;
    int32_t reserved;
    void *invoke;
    void *descriptor;
} GXGBlockLiteral;

typedef struct {
    unsigned long reserved;
    unsigned long size;
    const char *signature;
} GXGBlockDescriptor;

/// The block's type encoding, or NULL when it carries none. Swift closures carry
/// one; the flag says whether the descriptor has the field at all.
static const char *GXGBlockSignature(id block) {
    if (block == nil) {
        return NULL;
    }
    GXGBlockLiteral *literal = (__bridge void *)block;
    if ((literal->flags & (1u << 30)) == 0 || literal->descriptor == NULL) {
        return NULL;
    }
    const GXGBlockDescriptor *descriptor = literal->descriptor;
    return descriptor->signature;
}

/// Calls the block Galaxy handed over with the outcome, matching the shape it
/// turned out to have: one BOOL, a BOOL and an error, or only an error.
static void GXGCallCompletion(id completion, BOOL hosted) {
    if (completion == nil) {
        GXGTrace("no completion block given");
        return;
    }
    const char *signature = GXGBlockSignature(completion);
    GXGTrace("completion block signature %s", signature != NULL ? signature : "(none)");

    BOOL takesBool = signature != NULL && strchr(signature, 'B') != NULL;
    BOOL takesError = signature != NULL && strstr(signature, "\"NSError\"") != NULL;
    NSError *error = nil;
    if (!hosted) {
        error = [NSError errorWithDomain:@"com.tsangbaby.galaxy.pullover"
                                   code:1
                               userInfo:@{
                                   NSLocalizedDescriptionKey : @"PullOver X did not host the app"
                               }];
    }

    if (takesBool && takesError) {
        ((void (^)(BOOL, id))completion)(hosted, error);
    } else if (takesBool) {
        ((void (^)(BOOL))completion)(hosted);
    } else if (takesError) {
        ((void (^)(id))completion)(error);
    } else {
        ((void (^)(BOOL))completion)(hosted);
    }
    GXGTrace("completion called: %s", hosted ? "hosted" : "not hosted");
}

#pragma mark - POSwiftObjCRuntimeBridge

/// The class Galaxy looks for. Implemented here so that a device without a
/// modern PullOver X still has one; a real one, when it exists, is loaded first
/// and this definition is simply ignored.
@interface POSwiftObjCRuntimeBridge : NSObject
+ (void)openTemporaryNativeAppWithBundleId:(NSString *)bundleID completion:(id)completion;
@end

@implementation POSwiftObjCRuntimeBridge

+ (void)openTemporaryNativeAppWithBundleId:(NSString *)bundleID completion:(id)completion {
    GXGTrace("bridge asked to open %s", GXGText(bundleID).UTF8String);

    Class api = GXGPullOverAPIClass();
    if (api == Nil) {
        GXGTrace("no POXExternalAPI: PullOver X cannot host it");
        GXGFinishHandover(NO);
        GXGCallCompletion(completion, NO);
        return;
    }
    if (bundleID.length == 0) {
        GXGTrace("no bundle id given");
        GXGFinishHandover(NO);
        GXGCallCompletion(completion, NO);
        return;
    }

    NSString *asked = [bundleID copy];
    GXGBeginHandover(asked);

    void (^callback)(NSInteger) = ^(NSInteger outcome) {
        BOOL hosted = outcome == GXGOutcomeHostedVisible;
        GXGTrace("pullover %s -> %s", asked.UTF8String, GXGOutcomeName(outcome).UTF8String);
        GXGFinishHandover(hosted);
        GXGCallCompletion(completion, hosted);
    };
    ((void (*)(id, SEL, NSString *, id))objc_msgSend)(api,
                                                     @selector(openApplication:completion:),
                                                     asked,
                                                     callback);
}

@end

#pragma mark - POApplicationHelper mirrors

// TEMP DIAG: what PullOver X really offers, written to the trace once its
// classes are there. Gone before the package ships.
static void GXGDumpPullOver(void);

/// Galaxy reads these while it waits for the handover. PullOver X 1.7 has the
/// class but none of these methods, so without them Galaxy never gets past its
/// availability check. Each one answers from the single handover above.

static BOOL GXGCanAcceptTemporaryExternalOpen(id self, SEL _cmd) {
    GXGTrace("PO canAcceptTemporaryExternalOpen -> YES");
    return YES;
}

static BOOL GXGIsPreparingNativeExternalActivation(id self, SEL _cmd) {
    GXGTrace("PO isPreparingNativeExternalActivation -> NO");
    return NO;
}

static BOOL GXGPOIsOpened(id self, SEL _cmd) {
    BOOL opened = GXGIsHosted();
    GXGTrace("PO isOpened -> %s", opened ? "YES" : "NO");
    return opened;
}

static unsigned long long GXGPOExternalOpenStateGeneration(id self, SEL _cmd) {
    unsigned long long generation = GXGCurrentGeneration();
    GXGTrace("PO externalOpenStateGeneration -> %llu", generation);
    return generation;
}

static id GXGPOActiveTemporaryExternalBundleIdentifier(id self, SEL _cmd) {
    NSString *bundleID = GXGActiveBundleID();
    GXGTrace("PO activeTemporaryExternalBundleIdentifier -> %s", GXGText(bundleID).UTF8String);
    return bundleID;
}

static id GXGPOActiveHostedBundleId(id self, SEL _cmd) {
    NSString *bundleID = GXGIsHosted() ? GXGActiveBundleID() : nil;
    GXGTrace("activeHostedBundleId -> %s", GXGText(bundleID).UTF8String);
    return bundleID;
}

/// Adds a method to a class or to its metaclass, but only when the class does
/// not already answer that selector: PullOver X's own version always wins.
static void GXGAddIfMissing(Class cls, BOOL toMetaclass, const char *selectorName, IMP implementation,
                            const char *types) {
    Class target = toMetaclass ? object_getClass(cls) : cls;
    SEL selector = sel_registerName(selectorName);
    if (class_getInstanceMethod(target, selector) != NULL) {
        return;
    }
    if (class_addMethod(target, selector, implementation, types)) {
        GXGTrace("added %s%s to %s", toMetaclass ? "+" : "-", selectorName, class_getName(cls));
    }
}

/// PullOver X is injected by the same loader, and may well be loaded after this
/// dylib: at load time its classes are not there yet, so installing the mirrors
/// is retried until both classes exist.
static BOOL GXGInstallMirrors(void) {
    BOOL ready = YES;
    Class helper = NSClassFromString(@"POApplicationHelper");
    if (helper == Nil) {
        ready = NO;
    } else {
        for (int metaclass = 1; metaclass >= 0; metaclass--) {
            GXGAddIfMissing(helper, metaclass == 1, "canAcceptTemporaryExternalOpen",
                            (IMP)GXGCanAcceptTemporaryExternalOpen, "B16@0:8");
            GXGAddIfMissing(helper, metaclass == 1, "isPreparingNativeExternalActivation",
                            (IMP)GXGIsPreparingNativeExternalActivation, "B16@0:8");
            GXGAddIfMissing(helper, metaclass == 1, "isOpened", (IMP)GXGPOIsOpened, "B16@0:8");
            GXGAddIfMissing(helper, metaclass == 1, "externalOpenStateGeneration",
                            (IMP)GXGPOExternalOpenStateGeneration, "Q16@0:8");
            GXGAddIfMissing(helper, metaclass == 1, "activeTemporaryExternalBundleIdentifier",
                            (IMP)GXGPOActiveTemporaryExternalBundleIdentifier, "@16@0:8");
        }
    }

    Class hostManager = NSClassFromString(@"ContextHostManager");
    if (hostManager == Nil) {
        return NO;
    }
    for (int metaclass = 1; metaclass >= 0; metaclass--) {
        GXGAddIfMissing(hostManager, metaclass == 1, "activeHostedBundleId",
                        (IMP)GXGPOActiveHostedBundleId, "@16@0:8");
    }
    return ready;
}

/// Tries again every quarter second, for fifteen seconds: long enough for the
/// loader to inject PullOver X, short enough that nothing keeps running.
static void GXGScheduleMirrorInstall(int attempt) {
    if (attempt > 60) {
        GXGTrace("giving up on PullOver X classes after %d attempts", attempt);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                       if (GXGInstallMirrors()) {
                           GXGTrace("mirrors installed on attempt %d", attempt);
                           GXGDumpPullOver();
                           return;
                       }
                       GXGScheduleMirrorInstall(attempt + 1);
                   });
}

#pragma mark - Entry point

// TEMP DIAG: what PullOver X and the device really offer, written to the trace
// file once, so a run afterwards says which surface was missing. Gone before
// the package ships.
static void GXGDumpClass(const char *name) {
    Class cls = NSClassFromString([NSString stringWithUTF8String:name]);
    if (cls == Nil) {
        GXGTrace("dump %s: missing", name);
        return;
    }
    GXGTrace("dump %s:", name);
    unsigned int count = 0;
    Method *methods = class_copyMethodList(object_getClass(cls), &count);
    for (unsigned int i = 0; i < count && i < 120; i++) {
        GXGTrace("  + %s %s", sel_getName(method_getName(methods[i])),
                 method_getTypeEncoding(methods[i]));
    }
    free(methods);
    methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count && i < 120; i++) {
        GXGTrace("  - %s %s", sel_getName(method_getName(methods[i])),
                 method_getTypeEncoding(methods[i]));
    }
    free(methods);
}

static void GXGDumpPullOver(void) {
    GXGDumpClass("POXExternalAPI");
    GXGDumpClass("POApplicationHelper");
    GXGDumpClass("ContextHostManager");
    GXGDumpClass("PullOverWindow");
    GXGDumpClass("PullOverViewController");
}

__attribute__((constructor)) static void GXGInitialize(void) {
    os_log(GXGLog(), "ApelinLoaded %{public}s", APELIN_BUILD_ID);
    GXGTraceReset();
    GXGTrace("loaded %s", APELIN_BUILD_ID);

    Class bridge = NSClassFromString(@"POSwiftObjCRuntimeBridge");
    if (bridge != Nil && bridge != [POSwiftObjCRuntimeBridge class]) {
        GXGTrace("a PullOver X bridge is already loaded; leaving it alone");
        return;
    }

    GXGScheduleMirrorInstall(0);

    GXGTrace("ready: bridge %s", bridge != Nil ? "present" : "missing");
}
