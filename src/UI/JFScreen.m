#import "JFScreen.h"
#import "JFBackRow.h"
#import "JFLog.h"

extern id JFNewHostController(JFScreen *screen);

/// Root view of every screen. BackRow assumes all subviews of a BRControl are
/// BRControls and sends them BRControl-only messages (-active, -windowMaxBoundsChanged,
/// ...). This view absorbs any such message (returning zero) so BackRow's tree walks
/// end here and never reach the plain UIKit views below it.
@interface JFScreenRootView : UIView
@end

@implementation JFScreenRootView

static Class JFBRControlClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = objc_getClass("BRControl"); });
    return cls;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel {
    NSMethodSignature *sig = [super methodSignatureForSelector:sel];
    if (!sig && [JFBRControlClass() instancesRespondToSelector:sel]) {
        sig = [JFBRControlClass() instanceMethodSignatureForSelector:sel];
    }
    return sig;
}

- (void)forwardInvocation:(NSInvocation *)invocation {
    SEL sel = invocation.selector;
    if (![JFBRControlClass() instancesRespondToSelector:sel]) {
        [super forwardInvocation:invocation];  // genuinely unknown: raise as usual
        return;
    }
    static NSMutableSet *logged;
    if (!logged) {
        logged = [NSMutableSet set];
    }
    NSString *name = NSStringFromSelector(sel);
    if (![logged containsObject:name]) {
        [logged addObject:name];
        JFLogDebug(@"absorbed BackRow message -%@ on screen root view", name);
    }
    NSUInteger length = invocation.methodSignature.methodReturnLength;
    if (length > 0) {
        void *zero = calloc(1, length);
        [invocation setReturnValue:zero];
        free(zero);
    }
}

@end

@implementation JFScreen {
    UIView *_view;
    __weak id _controller;
}

- (UIView *)view {
    if (!_view) {
        _view = [[JFScreenRootView alloc] initWithFrame:CGRectMake(0, 0, 1280, 720)];
        _view.backgroundColor = [UIColor clearColor];
        [self viewDidLoad];
    }
    return _view;
}

- (id)controller {
    return _controller;
}

- (void)_attachController:(id)controller {
    _controller = controller;
}

- (void)viewDidLoad {}
- (void)viewWillAppear {}
- (void)viewDidDisappear {}
- (void)viewDidLayoutSubviews {}

// BREvent remoteAction values on Apple TV software 8.4.4. 1-7 confirmed on
// device. The rest follow the order of AppleTV.app's kBRRemote... name table
// (Menu, TopMenu, Up, Down, PlayPauseSelect, Left, Right, Rewind, FastForward,
// PlayPause, PlayPauseHold, Select, SkipAhead, SkipBack, Pause, Play, ...):
// the aluminium remote's own Play/Pause button is kBRRemotePlayPauseButton.
enum {
    kJFActionMenu = 1,
    kJFActionUp = 3,
    kJFActionDown = 4,
    kJFActionPlayPauseSelect = 5,
    kJFActionLeft = 6,
    kJFActionRight = 7,
    kJFActionPlayPause = 10,
    kJFActionPause = 15,
    kJFActionPlay = 16,
};

+ (JFRemoteButton)buttonForEvent:(id)rawEvent {
    id<JFBREvent> event = rawEvent;
    switch ([event remoteAction]) {
        case kJFActionMenu: return JFRemoteButtonMenu;
        case kJFActionUp: return JFRemoteButtonUp;
        case kJFActionDown: return JFRemoteButtonDown;
        case kJFActionPlayPauseSelect: return JFRemoteButtonSelect;
        case kJFActionLeft: return JFRemoteButtonLeft;
        case kJFActionRight: return JFRemoteButtonRight;
        case kJFActionPlayPause:
        case kJFActionPause:
        case kJFActionPlay: return JFRemoteButtonPlayPause;
        default: return JFRemoteButtonUnknown;
    }
}

// BREvent values from the aluminium remote (seen on device): 1 = press,
// 2 = repeat while held (after ~0.5 s, then every ~0.1 s), 0 = release.
// Menu arrives as a lone press.
enum {
    kJFValueRelease = 0,
    kJFValuePress = 1,
    kJFValueRepeat = 2,
};

- (BOOL)handleEvent:(id)rawEvent {
    JFRemoteButton button = [JFScreen buttonForEvent:rawEvent];
    int value = [(id<JFBREvent>)rawEvent value];
    if (button == JFRemoteButtonUnknown || button == JFRemoteButtonPlayPause) {
        // Rare buttons: log them, so new ones can be mapped from the log.
        JFLogDebug(@"event action=%d value=%d%@", [(id<JFBREvent>)rawEvent remoteAction], value,
              button == JFRemoteButtonUnknown ? @" (not mapped)" : @" (play/pause)");
    }
    if (button == JFRemoteButtonUnknown) {
        return NO;
    }
    if (button == JFRemoteButtonMenu) {
        // Go back on the press. BackRow never sees Menu from a screen: its
        // BRController would pop a second time on any Menu event that follows.
        if (value == kJFValuePress && ![self handleButton:JFRemoteButtonMenu]) {
            [self popScreen];
        }
        return YES;
    }
    if (value == kJFValuePress) {
        return [self handleButton:button];
    }
    if (value == kJFValueRepeat && (button == JFRemoteButtonUp || button == JFRemoteButtonDown ||
                                    button == JFRemoteButtonLeft || button == JFRemoteButtonRight)) {
        // Held arrow: move again. (Held Select/Play must not re-open things.)
        _handlingRepeat = YES;
        [self handleButton:button];
        _handlingRepeat = NO;
        return [self handlesButton:button];
    }
    // Releases, and repeats of other buttons.
    return [self handlesButton:button];
}

- (BOOL)handlesButton:(JFRemoteButton)button {
    return NO;
}

- (BOOL)handleButton:(JFRemoteButton)button {
    return NO;
}

- (void)pushScreen:(JFScreen *)screen {
    id stack = [_controller stack];
    id next = [JFScreen controllerForScreen:screen];
    if (stack && next) {
        [stack pushController:next];
    } else {
        JFLog(@"pushScreen failed: stack=%@ controller=%@", stack, next);
    }
}

- (void)popScreen {
    [[_controller stack] popController];
}

- (void)replaceWithScreen:(JFScreen *)screen {
    id stack = [_controller stack];
    id next = [JFScreen controllerForScreen:screen];
    if (stack && next) {
        [stack swapController:next];
    }
}

+ (id)controllerForScreen:(JFScreen *)screen {
    return JFNewHostController(screen);
}

@end
