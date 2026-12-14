#import <UIKit/UIKit.h>
#import "JFItem.h"

/// One poster or thumbnail with a title and subtitle underneath.
@interface JFTileView : UIView

+ (CGSize)imageSizeForShape:(JFImageShape)shape;
/// Full tile size (image plus the two text lines).
+ (CGSize)sizeForShape:(JFImageShape)shape;

- (instancetype)initWithShape:(JFImageShape)shape;

@property (nonatomic, readonly) JFImageShape shape;
@property (nonatomic, strong) JFItem *item;     // nil shows an empty placeholder
@property (nonatomic) BOOL showsSeriesTitle;    // episodes: title = series name, subtitle = S1:E2 · name
@property (nonatomic, getter=isHighlighted) BOOL highlighted;
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated;
/// Starts the image download (tiles off screen skip it until they come close).
- (void)loadImage;

@end
