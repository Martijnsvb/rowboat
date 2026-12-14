#import "JFBackRow.h"
#import "JFLog.h"
#import "JFDebug.h"

static void JFCopyMethods(Class from, Class to) {
    unsigned int count = 0;
    Method *methods = class_copyMethodList(from, &count);
    for (unsigned int i = 0; i < count; i++) {
        SEL sel = method_getName(methods[i]);
        const char *name = sel_getName(sel);
        // Never copy ARC/runtime plumbing or one-time initializers.
        if (strcmp(name, ".cxx_destruct") == 0 || strcmp(name, "load") == 0 || strcmp(name, "initialize") == 0) {
            continue;
        }
        class_replaceMethod(to, sel, method_getImplementation(methods[i]), method_getTypeEncoding(methods[i]));
    }
    free(methods);
}

Class JFMakeSubclass(const char *superName, const char *name, Class mixin) {
    Class existing = objc_getClass(name);
    if (existing) {
        return existing;
    }
    Class superclass = objc_getClass(superName);
    if (!superclass) {
        JFLog(@"BackRow class %s not found; cannot create %s", superName, name);
        return Nil;
    }
    Class cls = objc_allocateClassPair(superclass, name, 0);
    JFCopyMethods(mixin, cls);
    JFCopyMethods(object_getClass(mixin), object_getClass(cls));
    objc_registerClassPair(cls);
    JFLog(@"created %s : %s", name, superName);
    return cls;
}

id JFApplicationStack(void) {
    return [[objc_getClass("BRApplicationStackManager") singleton] stack];
}

// Implemented in JFAppliance.m / JFHostController.m
extern Class JFApplianceMixinClass(void);
extern Class JFHostControllerMixinClass(void);

static Class gAppliance;
static Class gHostController;

Class JFApplianceClass(void) { return gAppliance; }
Class JFHostControllerClass(void) { return gHostController; }

void JFRegisterBackRowClasses(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gHostController = JFMakeSubclass("BRController", "JFHostController", JFHostControllerMixinClass());
        gAppliance = JFMakeSubclass("BRBaseAppliance", "JFAppliance", JFApplianceMixinClass());
    });
}

// Runs when beigelist7 loads the bundle, before it asks for the principal class.
@interface JFBootstrap : NSObject
@end

static NSUncaughtExceptionHandler *gPreviousHandler;

// Records why the AppleTV process died (the crash report only has addresses),
// then hands over to whatever handler was installed before us.
static void JFUncaughtException(NSException *exception) {
    JFLog(@"UNCAUGHT %@: %@\n%@", exception.name, exception.reason,
          [exception.callStackSymbols componentsJoinedByString:@"\n"]);
    [NSThread sleepForTimeInterval:0.2];  // let the async log write finish
    if (gPreviousHandler) {
        gPreviousHandler(exception);
    }
}

@implementation JFBootstrap
+ (void)load {
    JFLog(@"Rowboat bundle loaded");
    gPreviousHandler = NSGetUncaughtExceptionHandler();
    NSSetUncaughtExceptionHandler(&JFUncaughtException);
    JFRegisterBackRowClasses();
#ifdef DEBUG
    JFDebugStartSnapshotWatcher();
#endif
    JFStartSessionWatcher();
    JFInstallMainMenuHook();
}
@end
