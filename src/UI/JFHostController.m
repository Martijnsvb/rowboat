// JFHostController : BRController (created at runtime, see JFBackRow.m).
// Hosts one JFScreen's view and forwards remote events and stack lifecycle.

#import "JFBackRow.h"
#import "JFScreen.h"
#import "JFLog.h"

@interface JFScreen (Host)
- (void)_attachController:(id)controller;
@end

static const void *kScreenKey = &kScreenKey;

static JFScreen *JFScreenOf(id controller) {
    return objc_getAssociatedObject(controller, kScreenKey);
}

@interface JFHostControllerMixin : NSObject
@end

@implementation JFHostControllerMixin

- (void)layoutSubviews {
    // Every screen covers the whole controller, so BackRow's opaque background
    // under it would only cost the GPU another full-screen fill per frame.
    UIView *host = (UIView *)self;  // the mixin's methods run on a BRController (a UIView)
    if (host.backgroundColor) {
        host.backgroundColor = nil;
    }
    JF_SUPER0(JFHostControllerClass(), void, _cmd);
    JFScreen *screen = JFScreenOf(self);
    UIView *content = screen.view;
    content.frame = host.bounds;
    // BackRow sets geometryFlipped on BRKeyCommandControl (an ancestor of every
    // controller; Front Row heritage), which turns ordinary UIKit content upside
    // down. UIKit content must have the same flippedness as its window: if it
    // differs, flip the screen's root layer back.
    if (content.window &&
        content.layer.contentsAreFlipped != content.window.layer.contentsAreFlipped) {
        content.layer.geometryFlipped = !content.layer.geometryFlipped;
    }
    [screen viewDidLayoutSubviews];
}

// BackRow's focus engine (-[BRControl initialFocus]) walks a control's subviews
// and sends BRControl-only messages (-active, -acceptsFocus) to each, which plain
// UIKit views do not implement. Opting out keeps it away from the screen's views;
// remote events still arrive through -brEventAction:.
- (BOOL)inhibitsFocusForChildren {
    return YES;
}

- (BOOL)brEventAction:(id)event {
    JFScreen *screen = JFScreenOf(self);
    BOOL handled = screen && [screen handleEvent:event];
    if (handled) {
        return YES;
    }
    return JF_SUPER1(JFHostControllerClass(), BOOL, _cmd, id, event);
}

- (void)wasPushed {
    JF_SUPER0(JFHostControllerClass(), void, _cmd);
    [JFScreenOf(self) viewWillAppear];
}

- (void)wasExhumed {
    JF_SUPER0(JFHostControllerClass(), void, _cmd);
    [JFScreenOf(self) viewWillAppear];
}

- (void)wasBuried {
    JF_SUPER0(JFHostControllerClass(), void, _cmd);
    [JFScreenOf(self) viewDidDisappear];
}

- (void)wasPopped {
    JF_SUPER0(JFHostControllerClass(), void, _cmd);
    [JFScreenOf(self) viewDidDisappear];
}

@end

Class JFHostControllerMixinClass(void) {
    return [JFHostControllerMixin class];
}

id JFNewHostController(JFScreen *screen) {
    Class cls = JFHostControllerClass();
    if (!cls || !screen) {
        return nil;
    }
    UIView *controller = [[cls alloc] init];
    objc_setAssociatedObject(controller, kScreenKey, screen, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [screen _attachController:controller];
    if (screen.title) {
        [controller setTitle:screen.title];
    }
    screen.view.frame = controller.bounds;
    screen.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [controller addSubview:screen.view];
    return controller;
}
