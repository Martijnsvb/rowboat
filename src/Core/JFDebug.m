#import "JFDebug.h"
#import "JFTextEntry.h"
#import "JFLog.h"
#import <UIKit/UIKit.h>
#import "JFBackRow.h"
#import <objc/message.h>

// Debug builds only: in release builds (make package FINALPACKAGE=1) this file
// compiles to nothing, and the callers leave out their calls.
#ifdef DEBUG

static NSString *const kOutput = @"/var/mobile/Library/Logs/jf-snap.png";

static UIWindow *JFSnapshotWindow(void) {
    UIWindow *best = [UIApplication sharedApplication].keyWindow;
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        if (!window.hidden && window.bounds.size.width > best.bounds.size.width) {
            best = window;
        }
    }
    return best;
}

static void JFTakeSnapshot(BOOL renderLayers) {
    UIWindow *window = JFSnapshotWindow();
    if (!window) {
        JFLog(@"snapshot: no window");
        return;
    }
    CGSize size = window.bounds.size;
    UIGraphicsBeginImageContextWithOptions(size, YES, 1.0);
    // "layers" in the request: render the layer tree instead. drawViewHierarchy
    // gives a black frame over video; this shows the UI (the video itself stays black).
    BOOL ok = NO;
    if (!renderLayers) {
        ok = [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:NO];
    }
    if (!ok) {
        [window.layer renderInContext:UIGraphicsGetCurrentContext()];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    [UIImagePNGRepresentation(image) writeToFile:kOutput atomically:YES];
    JFLog(@"snapshot: %.0fx%.0f written (drawViewHierarchy %@)", size.width, size.height, ok ? @"ok" : @"failed");
}


/// Writes the window's layer tree, to find what the GPU composites every frame.
static void JFDumpLayer(CALayer *layer, NSInteger depth, NSMutableString *out, NSInteger *count) {
    (*count)++;
    CGRect f = [layer convertRect:layer.bounds toLayer:nil];
    NSMutableArray *flags = [NSMutableArray array];
    if (layer.hidden) [flags addObject:@"HIDDEN"];
    if (layer.opaque) [flags addObject:@"opaque"];
    if (layer.masksToBounds) [flags addObject:@"masks"];
    if (layer.cornerRadius > 0) [flags addObject:[NSString stringWithFormat:@"radius=%.0f", layer.cornerRadius]];
    if (layer.mask) [flags addObject:@"MASKLAYER"];
    if (layer.shouldRasterize) [flags addObject:@"raster"];
    if (layer.shadowOpacity > 0) [flags addObject:@"SHADOW"];
    if (layer.contents) [flags addObject:@"contents"];
    if (layer.backgroundColor && CGColorGetAlpha(layer.backgroundColor) > 0) {
        [flags addObject:[NSString stringWithFormat:@"bg(a=%.2f)", CGColorGetAlpha(layer.backgroundColor)]];
    }
    if (layer.opacity < 1) [flags addObject:[NSString stringWithFormat:@"alpha=%.2f", layer.opacity]];
    if (!CATransform3DIsIdentity(layer.transform)) [flags addObject:@"transform"];
    if (layer.geometryFlipped) [flags addObject:@"flipped"];
    if ([layer.delegate isKindOfClass:[UILabel class]] && [(UILabel *)layer.delegate text].length) {
        [flags addObject:[NSString stringWithFormat:@"text=\"%@\"",
            [[(UILabel *)layer.delegate text] stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"]]];
    }
    NSString *owner = layer.delegate ? NSStringFromClass([(id)layer.delegate class]) : @"-";
    [out appendFormat:@"%@%@ (%@) [%.0f,%.0f %.0fx%.0f] %@\n", [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0],
        NSStringFromClass([layer class]), owner, f.origin.x, f.origin.y, f.size.width, f.size.height,
        [flags componentsJoinedByString:@" "]];
    if (depth > 40) return;
    for (CALayer *sub in layer.sublayers) {
        JFDumpLayer(sub, depth + 1, out, count);
    }
}

static void JFDumpLayers(void) {
    NSMutableString *out = [NSMutableString string];
    NSInteger count = 0;
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        [out appendFormat:@"=== window %@ hidden=%d level=%.0f\n", NSStringFromClass([window class]), window.hidden, window.windowLevel];
        JFDumpLayer(window.layer, 0, out, &count);
    }
    [out writeToFile:@"/var/mobile/Library/Logs/jf-layers.txt" atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    JFLog(@"layers: %ld dumped", (long)count);
}

static NSString *JFTakeRequest(NSString *name) {
    NSString *path = [@"/var/mobile/Library/Logs" stringByAppendingPathComponent:name];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) {
        return nil;
    }
    NSString *body = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL] ?: @"";
    [fm removeItemAtPath:path error:NULL];
    return [body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static BOOL gOffline;
BOOL JFDebugOffline(void) { return gOffline; }

static void JFOpen(NSString *identifier) {
    if ([identifier isEqualToString:@"offline"] || [identifier isEqualToString:@"online"]) {
        gOffline = [identifier isEqualToString:@"offline"];
        JFLog(@"debug: API requests %@", gOffline ? @"fail (offline)" : @"work again");
        return;
    }
    if ([identifier isEqualToString:@"launch"]) {  // the main menu's own path into the app
        JFLaunchFromMainMenu();
        return;
    }
    id controller = JFControllerForIdentifier(identifier);
    id stack = JFApplicationStack();
    JFLog(@"debug open %@: controller=%@ stack=%@", identifier, controller ? @"yes" : @"no", stack ? @"yes" : @"no");
    if (controller && stack) {
        [stack pushController:controller];
    }
}

/// "down" taps a button; "down:2.5" holds it for 2.5 s (press, repeats, release),
/// mimicking the aluminium remote.
static void JFPressKeys(NSArray *names, NSUInteger index) {
    if (index >= names.count) {
        return;
    }
    NSArray *parts = [names[index] componentsSeparatedByString:@":"];
    NSString *name = [parts[0] lowercaseString];
    double hold = parts.count > 1 ? [parts[1] doubleValue] : 0;
    NSDictionary *actions = @{@"menu": @1, @"up": @3, @"down": @4, @"select": @5, @"play": @10,
                              @"left": @6, @"right": @7};
    NSNumber *action = actions[name];
    id stack = JFApplicationStack();
    Class eventClass = objc_getClass("BREvent");
    // Only ever drive this app's own screens: a key meant for the app must never
    // land in the system UI (Settings, the iTunes Store sign-in...). A press that
    // is under way (the release of a held key) still completes.
    id top = [stack respondsToSelector:@selector(peekController)] ? [stack performSelector:@selector(peekController)] : nil;
    // The arrow keys may also move around the main menu (to look at this app's tile).
    BOOL arrow = [@[@"up", @"down", @"left", @"right"] containsObject:name];
    BOOL mainMenu = top && [top isKindOfClass:objc_getClass("ATVMainMenuController")];
    if (!top || !([top isKindOfClass:JFHostControllerClass()] || [JFTextEntry isAppTextEntry:top] || (arrow && mainMenu))) {
        JFLog(@"debug keys refused: the top screen is %@, not one of this app's", top ? NSStringFromClass([top class]) : @"unknown");
        return;  // drops the rest of the sequence too
    }
    // Injected events bypass the screensaver's idle tracking: count them as activity,
    // and let a press while the screensaver shows just dismiss it, like the remote does.
    id saver = [objc_getClass("ATVScreenSaverManager") respondsToSelector:@selector(singleton)]
        ? [objc_getClass("ATVScreenSaverManager") performSelector:@selector(singleton)] : nil;
    if (saver && hold == 0) {
        BOOL showing = [saver respondsToSelector:@selector(isScreenSaverShowing)] &&
                       ((char (*)(id, SEL))objc_msgSend)(saver, @selector(isScreenSaverShowing));
        if (showing && [saver respondsToSelector:@selector(_dismissScreenSaver:)]) {
            [saver performSelector:@selector(_dismissScreenSaver:) withObject:nil];
            JFLog(@"debug key %@: dismissed the screensaver", names[index]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                JFPressKeys(names, index + 1);
            });
            return;
        }
        if ([saver respondsToSelector:@selector(_updateActivity:)]) {
            [saver performSelector:@selector(_updateActivity:) withObject:nil];
        }
    }
    if (action && stack && eventClass) {
        // Like the real remote: Menu is a lone press, other buttons press + release.
        [stack brEventAction:[eventClass eventWithAction:action.intValue value:1]];
        JFLog(@"debug key %@", names[index]);
        if (action.intValue != 1) {
            // Held: the remote repeats (value 2) after ~0.5 s, every ~0.1 s, until release.
            for (double t = 0.5; t < hold; t += 0.1) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [stack brEventAction:[eventClass eventWithAction:action.intValue value:2]];
                });
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(hold * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [stack brEventAction:[eventClass eventWithAction:action.intValue value:0]];
            });
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((hold + 0.6) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        JFPressKeys(names, index + 1);
    });
}

void JFDebugStartSnapshotWatcher(void) {
    static dispatch_source_t timer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                                  NSEC_PER_SEC, NSEC_PER_SEC / 4);
        dispatch_source_set_event_handler(timer, ^{
            NSString *open = JFTakeRequest(@"jf-open.request");
            if (open.length) {
                JFOpen(open);
            }
            NSString *keys = JFTakeRequest(@"jf-key.request");
            if (keys.length) {
                JFPressKeys([keys componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]], 0);
            }
            if (JFTakeRequest(@"jf-layers.request")) {
                JFDumpLayers();
            }
            NSString *snap = JFTakeRequest(@"jf-snap.request");
            if (snap) {
                JFTakeSnapshot([snap isEqualToString:@"layers"]);
            }
        });
        dispatch_resume(timer);
    });
}

#endif
