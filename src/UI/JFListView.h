#import <UIKit/UIKit.h>

/// One row of a JFListView: a title, an optional line under it and an optional
/// value on the right.
@interface JFListRow : NSObject
+ (instancetype)rowWithTitle:(NSString *)title detail:(NSString *)detail value:(NSString *)value;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *detail;
@property (nonatomic, copy) NSString *value;
@property (nonatomic) BOOL valueHighlighted;  // value in the accent colour
@property (nonatomic, copy) void (^action)(void);
@end

/// A vertical list of rows with a white bar behind the focused one, like the
/// option panel. Scrolls to keep the focused row in view.
@interface JFListView : UIView
@property (nonatomic, copy) NSArray *rows;        // JFListRow; setting it rebuilds the views
@property (nonatomic) NSInteger focus;
@property (nonatomic, readonly) JFListRow *focusedRow;
/// Up/Down. Returns NO at either end.
- (BOOL)moveFocus:(NSInteger)delta;
/// Re-reads the rows' texts (after a value changed).
- (void)refresh;
@end
