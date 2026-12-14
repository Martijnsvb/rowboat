#import <UIKit/UIKit.h>

/// Remote buttons, mapped from BackRow's BREvent remoteAction values.
typedef NS_ENUM(NSInteger, JFRemoteButton) {
    JFRemoteButtonUnknown = 0,
    JFRemoteButtonMenu,
    JFRemoteButtonSelect,
    JFRemoteButtonPlayPause,
    JFRemoteButtonUp,
    JFRemoteButtonDown,
    JFRemoteButtonLeft,
    JFRemoteButtonRight,
};

/// One full screen of the app: a plain UIKit view hierarchy hosted inside a
/// BackRow controller (JFHostController). Subclass it; BackRow is never seen.
@interface JFScreen : NSObject

@property (nonatomic, strong, readonly) UIView *view;
@property (nonatomic, weak, readonly) id controller;   // the BRController hosting this screen
@property (nonatomic, copy) NSString *title;

/// Override to build `self.view`'s contents. Called once, lazily.
- (void)viewDidLoad;
/// Pushed onto the stack, or uncovered again.
- (void)viewWillAppear;
/// Popped, or covered by another screen.
- (void)viewDidDisappear;
/// `self.view` got its final size (also after size changes). Lay out here.
- (void)viewDidLayoutSubviews;

/// Raw BREvent. Default: maps it and calls -handleButton: on press, and again
/// for each repeat the remote sends while an arrow is held. Menu is always consumed: -handleButton:Menu
/// runs on the press, and if that returns NO the screen pops itself.
/// Return NO to let BackRow handle an event.
- (BOOL)handleEvent:(id)event;
/// Called on button press. Return YES if handled (then also override -handlesButton:).
- (BOOL)handleButton:(JFRemoteButton)button;
/// YES for buttons this screen consumes, so their release events are swallowed too.
- (BOOL)handlesButton:(JFRemoteButton)button;
/// YES while -handleButton: runs for a held button's repeat (not its first press).
@property (nonatomic, readonly) BOOL handlingRepeat;
/// Maps a BREvent to a button.
+ (JFRemoteButton)buttonForEvent:(id)event;

- (void)pushScreen:(JFScreen *)screen;
- (void)popScreen;
/// Replaces this screen on the stack (no back-navigation to it).
- (void)replaceWithScreen:(JFScreen *)screen;

/// A new BackRow controller hosting `screen`, ready to push or return to BackRow.
+ (id)controllerForScreen:(JFScreen *)screen;

@end
