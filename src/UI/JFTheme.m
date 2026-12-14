#import "JFTheme.h"

@implementation JFTheme

+ (UIFont *)fontOfSize:(CGFloat)size weight:(JFFontWeight)weight {
    NSArray *names;
    switch (weight) {
        case JFFontWeightLight:  names = @[@"HelveticaNeue-Light", @"HelveticaNeue", @"Helvetica"]; break;
        case JFFontWeightMedium: names = @[@"HelveticaNeue-Medium", @"HelveticaNeue-Bold", @"Helvetica-Bold"]; break;
        case JFFontWeightBold:   names = @[@"HelveticaNeue-Bold", @"Helvetica-Bold", @"Arial-BoldMT"]; break;
        default:                 names = @[@"HelveticaNeue", @"Helvetica", @"ArialMT"]; break;
    }
    for (NSString *name in names) {
        UIFont *font = [UIFont fontWithName:name size:size];
        if (font) {
            return font;
        }
    }
    return [UIFont systemFontOfSize:size];
}

+ (UIColor *)backgroundColor {
    return [UIColor colorWithRed:0.06 green:0.06 blue:0.09 alpha:1];
}

+ (UIColor *)primaryTextColor {
    return [UIColor whiteColor];
}

+ (UIColor *)secondaryTextColor {
    return [UIColor colorWithWhite:0.72 alpha:1];
}

+ (UIColor *)accentColor {
    return [UIColor colorWithRed:0.67 green:0.36 blue:0.76 alpha:1];  // Jellyfin purple
}

@end
