#import <UIKit/UIKit.h>
#import "JFItem.h"

/// A vertically scrolling grid of tiles. Only rows near the visible area have
/// tile views, so libraries with thousands of items stay cheap on the A5.
@interface JFGridView : UIView

- (instancetype)initWithShape:(JFImageShape)shape;

@property (nonatomic, readonly) JFImageShape shape;
@property (nonatomic) NSInteger count;                       // total number of items
@property (nonatomic, copy) JFItem *(^itemAtIndex)(NSInteger index);  // nil while not loaded yet
@property (nonatomic, copy) void (^needsIndex)(NSInteger index);      // asks the owner to load a page
@property (nonatomic) BOOL showsSeriesTitle;
@property (nonatomic, getter=isActive) BOOL active;
@property (nonatomic) NSInteger focusedIndex;
@property (nonatomic, readonly) NSInteger columns;

/// Re-reads items for the tiles on screen (after a page arrived).
- (void)reloadVisible;
/// Moves focus by whole rows / single columns. Returns NO at the edges.
- (BOOL)moveRows:(NSInteger)delta;
- (BOOL)moveColumns:(NSInteger)delta;

@end
