// JFAppliance : BRBaseAppliance (created at runtime, see JFBackRow.m).
// Choosing the app on the main menu opens Home (JFInstallMainMenuHook).
// The categories are only used by `open` in the debug tools.

#import "JFBackRow.h"
#import "JFScreen.h"
#import "JFHelloScreen.h"
#import "JFQuickConnectScreen.h"
#import "JFPlayerScreen.h"
#import "JFSettings.h"
#import "JFHomeScreen.h"
#import "JFGridScreen.h"
#import "JFItemScreen.h"
#import "JFSettingsScreen.h"
#import "JFServerScreen.h"
#import "JFAPIClient.h"
#import "JFLog.h"

@interface JFApplianceMixin : NSObject
@end

@implementation JFApplianceMixin

- (id)applianceCategories {
    // Libraries come from the list the home screen saved last time; BackRow may
    // cache categories, so a new library shows up after the next restart.
    static NSArray *categories;
    static NSArray *builtFrom;
    NSArray *libraries = [JFSettings shared].isSignedIn ? [JFSettings shared].libraries : @[];
    if (!categories || ![builtFrom isEqualToArray:libraries]) {
        Class cat = objc_getClass("BRApplianceCategory");
        NSMutableArray *list = [NSMutableArray array];
        float order = 0;
        [list addObject:[cat categoryWithName:@"Home" identifier:@"home" preferredOrder:order++]];
        for (NSDictionary *library in libraries) {
            NSString *identifier = [@"library:" stringByAppendingString:library[@"Id"]];
            [list addObject:[cat categoryWithName:library[@"Name"] identifier:identifier preferredOrder:order++]];
        }
        [list addObject:[cat categoryWithName:@"Settings" identifier:@"settings" preferredOrder:order++]];
        [list addObject:[cat categoryWithName:@"Sign In" identifier:@"signin" preferredOrder:order++]];
        [list addObject:[cat categoryWithName:@"Diagnostics" identifier:@"hello" preferredOrder:order++]];
        categories = list;
        builtFrom = libraries;
    }
    return categories;
}

/// Home, for any caller that asks the appliance for its root controller.
/// (The main menu itself goes through JFInstallMainMenuHook.)
- (id)applianceController {
    JFLog(@"applianceController: opening Home");
    return JFControllerForIdentifier(@"home");
}

- (id)controllerForIdentifier:(id)identifier args:(id)args {
    JFLogDebug(@"controllerForIdentifier: %@ args: %@", identifier, args);
    return JFControllerForIdentifier(identifier);
}

@end

id JFControllerForIdentifier(NSString *identifier) {
    JFScreen *screen = nil;
    if ([identifier isEqualToString:@"hello"]) {
        screen = [[JFHelloScreen alloc] init];
    } else if ([identifier isEqualToString:@"settings"]) {
        screen = [[JFSettingsScreen alloc] init];
    } else if ([identifier isEqualToString:@"signin"]) {
        if ([JFSettings shared].serverURL) {
            screen = [[JFQuickConnectScreen alloc] init];
        } else {
            JFServerScreen *server = [[JFServerScreen alloc] init];
            server.onChosen = ^(JFServerScreen *chosen) {
                [chosen replaceWithScreen:[[JFQuickConnectScreen alloc] init]];
            };
            screen = server;
        }
    } else if ([identifier isEqualToString:@"home"]) {
        screen = JFSignedInScreen(^JFScreen *{ return [[JFHomeScreen alloc] init]; });
    } else if ([identifier hasPrefix:@"library:"]) {
        NSString *libraryId = [identifier substringFromIndex:@"library:".length];
        NSDictionary *library = nil;
        for (NSDictionary *candidate in [JFSettings shared].libraries) {
            if ([candidate[@"Id"] isEqualToString:libraryId]) library = candidate;
        }
        screen = JFSignedInScreen(^JFScreen *{
            return [JFGridScreen screenForLibraryId:libraryId name:library[@"Name"] ?: @"Library"
                                     collectionType:library[@"CollectionType"]];
        });
    } else if ([identifier hasPrefix:@"item:"]) {  // debug: item:<Type>:<Id> opens a detail screen
        NSArray *parts = [identifier componentsSeparatedByString:@":"];
        if (parts.count == 3) {
            JFItem *item = [[JFItem alloc] initWithDictionary:@{@"Type": parts[1], @"Id": parts[2], @"Name": @""}];
            screen = JFSignedInScreen(^JFScreen *{ return [[JFItemScreen alloc] initWithItem:item]; });
        }
    } else if ([identifier isEqualToString:@"play"]) {  // debug: play Continue Watching / newest
        screen = JFSignedInScreen(^JFScreen *{ return [[JFPlayerScreen alloc] initWithItem:nil]; });
    }
    return screen ? [JFScreen controllerForScreen:screen] : nil;
}

/// The server no longer accepts this device's sign-in: forget it, leave this
/// app's screens (they would only show errors) and show Sign In on top of the
/// app's menu.
static void JFSessionExpired(void) {
    JFSettings *settings = [JFSettings shared];
    if (!settings.isSignedIn) return;  // several requests fail at once: act once
    JFLog(@"session: the server rejected this sign-in; back to Sign In");
    [settings signOut];
    id stack = JFApplicationStack();
    NSArray *controllers = [stack respondsToSelector:@selector(controllers)] ? [stack controllers] : nil;
    id below = nil;  // the controller under this app's first screen: the app's menu
    for (id controller in controllers) {
        if ([controller isKindOfClass:JFHostControllerClass()]) break;
        below = controller;
    }
    if (!controllers.count || ![controllers.lastObject isKindOfClass:JFHostControllerClass()]) {
        return;  // not in this app right now: Sign In comes up when a screen needs it
    }
    if (below) {
        [stack popToController:below];
    }
    JFQuickConnectScreen *signIn = [[JFQuickConnectScreen alloc] init];
    signIn.notice = @"You were signed out. Sign in again.";
    signIn.onSignedIn = ^(JFQuickConnectScreen *screen) {
        [screen replaceWithScreen:[[JFHomeScreen alloc] init]];
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [stack pushController:[JFScreen controllerForScreen:signIn]];
    });
}

// ------------------------------------------------------------------ main menu

/// YES when the main menu item is this app: our appliance itself, or a
/// wrapper around it (beigelist7 loads "legacy" appliances like this one).
static BOOL JFIsOurAppliance(id item) {
    Class ours = JFApplianceClass();
    if (!item || !ours) return NO;
    if ([item isKindOfClass:ours]) return YES;
    // beigelist7 wraps it in an ATVMerchantAppliance; its BRApplianceInfo
    // carries our bundle identifier and principal class.
    if ([item respondsToSelector:@selector(applianceInfo)]) {
        id info = [item applianceInfo];
        NSString *principal = [info respondsToSelector:@selector(principalClassName)]
            ? [[info principalClassName] description] : nil;
        NSString *key = [info respondsToSelector:@selector(key)] ? [[info key] description] : nil;
        NSString *merchant = [info respondsToSelector:@selector(merchantIdentifier)]
            ? [[info merchantIdentifier] description] : nil;
        NSString *bundleId = [[NSBundle bundleForClass:[JFApplianceMixin class]] bundleIdentifier];
        if ([principal isEqualToString:@"JFAppliance"] || (bundleId && ([key isEqualToString:bundleId] ||
                                                                         [merchant isEqualToString:bundleId]))) {
            return YES;
        }
    }
    if ([item respondsToSelector:@selector(applianceInstance)]) {
        id inner = [item performSelector:@selector(applianceInstance)];
        if ([inner isKindOfClass:ours]) return YES;
    }
    if ([item respondsToSelector:@selector(legacyApplianceClass)]) {
        id cls = [item performSelector:@selector(legacyApplianceClass)];
        if (cls == (id)ours || [[cls description] isEqualToString:@"JFAppliance"]) return YES;
    }
    return NO;
}

/// The main menu pushes a chosen app with -[ATVMainMenuController _pushControllerForAppliance:].
/// beigelist7 replaces that with its own category list for apps like this one;
/// this hook goes first and opens Home instead. Other apps are left alone.
void JFInstallMainMenuHook(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class menu = objc_getClass("ATVMainMenuController");
        SEL sel = sel_registerName("_pushControllerForAppliance:");
        Method method = menu ? class_getInstanceMethod(menu, sel) : NULL;
        if (!method) {
            JFLog(@"main menu: _pushControllerForAppliance: not found; the app opens on its menu");
            return;
        }
        typedef void (*PushIMP)(id, SEL, id);
        __block PushIMP previous = NULL;
        IMP hook = imp_implementationWithBlock(^(id controller, id appliance) {
            if (JFIsOurAppliance(appliance)) {
                JFLog(@"main menu: opening Home (%@)", NSStringFromClass([appliance class]));
                id home = JFControllerForIdentifier(@"home");
                id stack = [controller respondsToSelector:@selector(stack)] ? [controller stack] : nil;
                if (home && (stack ?: JFApplicationStack())) {
                    [(stack ?: JFApplicationStack()) pushController:home];
                    return;
                }
            }
            previous(controller, sel, appliance);
        });
        previous = (PushIMP)method_setImplementation(method, hook);
        JFLog(@"main menu: hook installed");
    });
}

#ifdef DEBUG
/// Debug: choose this app the way the main menu does (see tools/atv.sh launch).
void JFLaunchFromMainMenu(void) {
    id stack = JFApplicationStack();
    id menu = nil;
    for (id controller in [stack controllers]) {
        if ([controller isKindOfClass:objc_getClass("ATVMainMenuController")]) menu = controller;
    }
    id ours = nil;
    for (NSString *key in @[@"appliances", @"otherAppliances", @"topShelfAppliances"]) {
        SEL sel = NSSelectorFromString(key);
        if (![menu respondsToSelector:sel]) continue;
        for (id item in [menu valueForKey:key]) {
            if (!ours && JFIsOurAppliance(item)) ours = item;
        }
    }
    JFLog(@"debug launch: main menu=%@ item=%@", menu ? @"yes" : @"no",
          ours ? NSStringFromClass([ours class]) : @"not found");
    if (menu && ours && [stack peekController] == menu) {
        ((void (*)(id, SEL, id))objc_msgSend)(menu, sel_registerName("_pushControllerForAppliance:"), ours);
    }
}
#endif

void JFStartSessionWatcher(void) {
    static id observer;
    if (observer) return;
    observer = [[NSNotificationCenter defaultCenter] addObserverForName:JFSessionExpiredNotification object:nil
                                                                  queue:[NSOperationQueue mainQueue]
                                                             usingBlock:^(NSNotification *note) { JFSessionExpired(); }];
}

Class JFApplianceMixinClass(void) {
    return [JFApplianceMixin class];
}
