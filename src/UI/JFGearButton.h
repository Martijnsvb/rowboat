#import <UIKit/UIKit.h>

/// A round gear button for the top of a screen. Focused: white disc, dark gear.
@interface JFGearButton : UIView
@property (nonatomic, getter=isSelected) BOOL selected;
- (void)setSelected:(BOOL)selected animated:(BOOL)animated;
@end
