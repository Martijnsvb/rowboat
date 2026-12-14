#import <UIKit/UIKit.h>
#import "JFItem.h"

/// A titled horizontal row of tiles that scrolls to keep the focused tile visible.
@interface JFShelfView : UIView

+ (CGFloat)heightForShape:(JFImageShape)shape;

- (instancetype)initWithTitle:(NSString *)title shape:(JFImageShape)shape;

@property (nonatomic, copy) NSString *title;
@property (nonatomic, readonly) JFImageShape shape;
@property (nonatomic, copy) NSArray *items;          // JFItem; keeps the focused item if it is still present
@property (nonatomic) BOOL showsSeriesTitle;
@property (nonatomic) CGFloat horizontalInset;       // default 90 (TV-safe area)
@property (nonatomic, getter=isActive) BOOL active;  // this row holds the focus
@property (nonatomic, readonly) NSInteger focusedIndex;
@property (nonatomic, readonly) JFItem *focusedItem;

/// Moves focus left (-1) or right (+1). Returns NO at either end.
- (BOOL)moveBy:(NSInteger)delta;

@end
