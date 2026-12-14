// JFBackRow.h - the only place that knows about BackRow, the private UI
// framework compiled into /Applications/AppleTV.app/AppleTV (software 8.4.x).
//
// AppleTV does not export its classes, so nothing here links against them.
// BackRow subclasses are created at runtime (JFMakeSubclass) from ordinary
// "mixin" classes, and BackRow objects are messaged through the informal
// declarations below. Signatures were taken from `otool -ov AppleTV`
// (see tools/objc2h.py). BOOL on armv7 is `signed char`, matching BackRow's `char`.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// ---------------------------------------------------------------- private API (informal)

@interface NSObject (JFBackRowPrivate)
// BRApplianceCategory
+ (id)categoryWithName:(NSString *)name identifier:(id)identifier preferredOrder:(float)order;
// BRController / BRControllerStack
- (id)stack;
- (void)pushController:(id)controller;
- (void)popController;
- (void)swapController:(id)controller;
- (double)timeStamp;
- (unsigned int)originator;
- (id)peekController;
- (NSArray *)controllers;
- (void)popToController:(id)controller;
- (void)setTitle:(NSString *)title;
// beigelist7 appliance wrappers
- (id)applianceInstance;
- (id)legacyApplianceClass;
- (NSArray *)appliances;
// BRAppliance / BRApplianceInfo
- (id)applianceInfo;
- (id)key;
- (id)principalClassName;
- (id)merchantIdentifier;
// BRApplicationStackManager
+ (id)singleton;
// BRControl / BREvent
- (BOOL)brEventAction:(id)event;
+ (id)eventWithAction:(int)action value:(int)value;
@end

/// The controller stack of the running AppleTV UI (BRApplicationStackManager).
id JFApplicationStack(void);

/// BREvent (remote button press/release). Cast events to id<JFBREvent>.
@protocol JFBREvent <NSObject>
- (int)remoteAction;
- (int)value;
- (BOOL)isDirectionalEvent;
- (NSString *)_actionDescription;
- (NSString *)_valueDescription;
@end

// ---------------------------------------------------------------- runtime subclassing

/// Creates (once) a class named `name` whose superclass is the BackRow class
/// `superName`, with every instance and class method of `mixin` copied onto it.
/// Mixins must not declare ivars, properties with storage, +load or +initialize.
Class JFMakeSubclass(const char *superName, const char *name, Class mixin);

/// Calls the superclass implementation from inside a mixin method.
/// `CLS` is the runtime class the mixin was copied onto.
#define JF_SUPER0(CLS, RET, SELECTOR) \
    ({ struct objc_super _jfs = { self, class_getSuperclass(CLS) }; \
       ((RET (*)(struct objc_super *, SEL))objc_msgSendSuper)(&_jfs, SELECTOR); })

#define JF_SUPER1(CLS, RET, SELECTOR, T1, A1) \
    ({ struct objc_super _jfs = { self, class_getSuperclass(CLS) }; \
       ((RET (*)(struct objc_super *, SEL, T1))objc_msgSendSuper)(&_jfs, SELECTOR, A1); })

#define JF_SUPER2(CLS, RET, SELECTOR, T1, A1, T2, A2) \
    ({ struct objc_super _jfs = { self, class_getSuperclass(CLS) }; \
       ((RET (*)(struct objc_super *, SEL, T1, T2))objc_msgSendSuper)(&_jfs, SELECTOR, A1, A2); })

// ---------------------------------------------------------------- our runtime classes

/// JFAppliance : BRBaseAppliance (the NSPrincipalClass of the bundle).
Class JFApplianceClass(void);
/// JFHostController : BRController, hosts one JFScreen.
Class JFHostControllerClass(void);
/// The BackRow controller for an appliance category identifier (JFAppliance.m).
id JFControllerForIdentifier(NSString *identifier);
/// Sends the user back to Sign In when the server rejects the session (JFAppliance.m).
void JFStartSessionWatcher(void);
/// Opens Home when this app is chosen on the main menu (JFAppliance.m).
void JFInstallMainMenuHook(void);
/// Debug: chooses this app the way the main menu does (JFAppliance.m).
#ifdef DEBUG
void JFLaunchFromMainMenu(void);
#endif
/// Registers all runtime classes. Called from +load.
void JFRegisterBackRowClasses(void);
