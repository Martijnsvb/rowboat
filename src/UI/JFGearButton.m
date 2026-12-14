#import "JFGearButton.h"
#import "JFTheme.h"

/// A gear outline with `teeth` teeth and a round hole, centred in `rect`.
static UIBezierPath *JFGearPath(CGRect rect, NSInteger teeth) {
    CGPoint c = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
    CGFloat outer = MIN(rect.size.width, rect.size.height) / 2;
    CGFloat inner = outer * 0.76;
    CGFloat hole = outer * 0.34;
    UIBezierPath *path = [UIBezierPath bezierPath];
    CGFloat step = 2 * M_PI / teeth;
    // Each tooth: flat top over 36% of the step, sloped sides over 10% each.
    for (NSInteger i = 0; i < teeth; i++) {
        CGFloat a = i * step - M_PI_2;
        CGFloat angles[4] = {a, a + step * 0.12, a + step * 0.48, a + step * 0.60};
        CGFloat radii[4] = {inner, outer, outer, inner};
        for (int k = 0; k < 4; k++) {
            CGPoint p = CGPointMake(c.x + radii[k] * cos(angles[k]), c.y + radii[k] * sin(angles[k]));
            if (i == 0 && k == 0) [path moveToPoint:p]; else [path addLineToPoint:p];
        }
        [path addArcWithCenter:c radius:inner startAngle:a + step * 0.60 endAngle:a + step clockwise:YES];
    }
    [path closePath];
    [path appendPath:[UIBezierPath bezierPathWithArcCenter:c radius:hole startAngle:0 endAngle:2 * M_PI clockwise:NO]];
    path.usesEvenOddFillRule = YES;
    return path;
}

@implementation JFGearButton {
    UIView *_disc;
    UIImageView *_gear;
    UIImage *_idleImage;      // grey gear
    UIImage *_focusedImage;   // dark gear on the white disc
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        _disc = [[UIView alloc] init];
        _disc.backgroundColor = [UIColor whiteColor];
        _disc.alpha = 0;
        [self addSubview:_disc];
        _gear = [[UIImageView alloc] init];
        [self addSubview:_gear];
        [self updateImage];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _disc.frame = b;
    _disc.layer.cornerRadius = b.size.width / 2;  // no masksToBounds: cheap
    _gear.frame = CGRectInset(b, b.size.width * 0.22, b.size.height * 0.22);
    if (!_idleImage || !CGSizeEqualToSize(_idleImage.size, _gear.bounds.size)) {
        [self updateImage];
    }
}

static UIImage *JFGearImage(CGSize size, UIColor *color) {
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    [color setFill];
    [JFGearPath(CGRectMake(0, 0, size.width, size.height), 8) fill];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)updateImage {
    CGSize size = _gear.bounds.size;
    if (size.width < 1) return;
    _idleImage = JFGearImage(size, [JFTheme secondaryTextColor]);
    _focusedImage = JFGearImage(size, [JFTheme backgroundColor]);
    [self applyFocus];
}

- (void)applyFocus {
    _disc.alpha = _selected ? 1 : 0;
    _gear.image = _selected ? _focusedImage : _idleImage;
    self.transform = _selected ? CGAffineTransformMakeScale(1.1, 1.1) : CGAffineTransformIdentity;
}

- (void)setSelected:(BOOL)selected {
    [self setSelected:selected animated:NO];
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    _selected = selected;
    if (animated) {
        [UIView animateWithDuration:0.2 animations:^{ [self applyFocus]; }];
    } else {
        [self applyFocus];
    }
}

@end
