#import <UIKit/UIKit.h>
#import "JFItem.h"
#import "JFScreen.h"

/// A horizontal row of text buttons (Play, Resume, ...). Scrolls sideways when
/// the buttons are wider than the row; give it 16 pt of room on each side for
/// the focused button's zoom.
@interface JFButtonRow : UIView
+ (CGFloat)height;
@property (nonatomic, copy) NSArray *titles;  // NSString
@property (nonatomic, getter=isActive) BOOL active;
@property (nonatomic) NSInteger focusedIndex;
- (BOOL)moveBy:(NSInteger)delta;
@end

/// Full-screen, darkened backdrop image of an item, cross-faded on change.
@interface JFBackdropView : UIView
/// Shows `item`'s backdrop after a short delay, so fast scrolling does not
/// download every backdrop along the way. nil keeps the current one.
- (void)showItem:(JFItem *)item;
@end

/// Centered spinner plus message for empty / loading / error states.
@interface JFStatusView : UIView
- (void)showLoading:(NSString *)message;
- (void)showMessage:(NSString *)message;
/// An error with "Press Select to try again" under it; Select runs `retry`.
- (void)showError:(NSString *)message retry:(void (^)(void))retry;
- (void)hide;
/// YES (and runs the retry) for Select while an error with a retry is shown.
- (BOOL)handleButton:(JFRemoteButton)button;
@property (nonatomic, readonly, getter=isShowingError) BOOL showingError;
@end

/// A list panel sliding in from the right, in sections of options with one
/// chosen option per section (audio tracks, subtitles...). Select picks an
/// option and keeps the panel open; Menu or Left closes it.
@interface JFOptionPanel : UIView
- (instancetype)initWithTitle:(NSString *)title;
/// Each: @{@"title": NSString, @"options": @[NSString], @"selected": NSNumber (index or -1)}.
@property (nonatomic, copy) NSArray *sections;
@property (nonatomic, copy) void (^onSelect)(NSInteger section, NSInteger option);
@property (nonatomic, copy) void (^onClose)(void);
@property (nonatomic, readonly, getter=isPresented) BOOL presented;
- (void)presentInView:(UIView *)parent;
- (void)dismiss;
/// Remote input while presented. Always YES.
- (BOOL)handleButton:(JFRemoteButton)button;
@end
