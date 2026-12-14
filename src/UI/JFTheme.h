#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, JFFontWeight) {
    JFFontWeightLight,
    JFFontWeightRegular,
    JFFontWeightMedium,
    JFFontWeightBold,
};

/// Fonts and colours. The Apple TV 3 renders named Helvetica Neue faces (what
/// AppleTV.app itself uses); never use +[UIFont systemFontOfSize:] here.
@interface JFTheme : NSObject
+ (UIFont *)fontOfSize:(CGFloat)size weight:(JFFontWeight)weight;
+ (UIColor *)backgroundColor;
+ (UIColor *)primaryTextColor;
+ (UIColor *)secondaryTextColor;
+ (UIColor *)accentColor;
@end
