#import "JFControls.h"
#import "JFImageLoader.h"
#import "JFTheme.h"

// ------------------------------------------------------------------ buttons

static const CGFloat kButtonHeight = 76;
static const CGFloat kButtonGap = 26;
static const CGFloat kButtonPad = 16;  // room for the focused button's zoom

@implementation JFButtonRow {
    NSMutableArray *_buttons;
    CGFloat _laidOutWidth;  // the width the buttons were last sized for
}

+ (CGFloat)height {
    return kButtonHeight + 12;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _buttons = [NSMutableArray array];
        self.clipsToBounds = YES;  // rectangular: cheap, unlike rounded masks
    }
    return self;
}

- (void)setTitles:(NSArray *)titles {
    _titles = [titles copy];
    for (UIView *button in _buttons) {
        [button removeFromSuperview];
    }
    [_buttons removeAllObjects];
    for (NSString *title in titles) {
        // A rounded background view with a clear label on top: no clipping needed.
        UIView *button = [[UIView alloc] init];
        button.layer.cornerRadius = 10;
        UILabel *label = [[UILabel alloc] init];
        label.text = title;
        label.font = [JFTheme fontOfSize:30 weight:JFFontWeightMedium];
        label.textAlignment = NSTextAlignmentCenter;
        label.backgroundColor = [UIColor clearColor];
        label.tag = 1;
        [button addSubview:label];
        [self addSubview:button];
        [_buttons addObject:button];
    }
    _laidOutWidth = -1;
    [self layoutButtons];
    _focusedIndex = MIN(_focusedIndex, MAX(0, (NSInteger)titles.count - 1));
    [self updateFocusAnimated:NO];
}

- (void)setActive:(BOOL)active {
    _active = active;
    [self updateFocusAnimated:YES];
}

- (void)setFocusedIndex:(NSInteger)focusedIndex {
    _focusedIndex = focusedIndex;
    [self updateFocusAnimated:NO];
}

- (void)updateFocusAnimated:(BOOL)animated {
    void (^changes)(void) = ^{
        for (NSUInteger i = 0; i < self->_buttons.count; i++) {
            UIView *button = self->_buttons[i];
            BOOL focused = self->_active && (NSInteger)i == self->_focusedIndex;
            button.backgroundColor = focused ? [UIColor whiteColor] : [UIColor colorWithWhite:1 alpha:0.14];
            [(UILabel *)[button viewWithTag:1] setTextColor:focused ? [UIColor colorWithWhite:0.08 alpha:1] : [UIColor whiteColor]];
            button.transform = focused ? CGAffineTransformMakeScale(1.06, 1.06) : CGAffineTransformIdentity;
        }
        [self scrollToFocused];
    };
    if (animated) {
        [UIView animateWithDuration:0.15 animations:changes];
    } else {
        changes();
    }
}

/// Keeps the focused button inside the row when the buttons are wider than it.
- (void)scrollToFocused {
    CGRect bounds = self.bounds;
    UIView *last = _buttons.lastObject;
    if (!last || bounds.size.width <= 0) return;
    CGFloat contentWidth = CGRectGetMaxX(last.frame) + kButtonPad;
    CGFloat x = 0;
    if (contentWidth > bounds.size.width && _focusedIndex < (NSInteger)_buttons.count) {
        UIView *button = _buttons[_focusedIndex];
        CGFloat left = button.center.x - button.bounds.size.width / 2 - kButtonPad;
        CGFloat right = button.center.x + button.bounds.size.width / 2 + kButtonPad;
        x = bounds.origin.x;
        if (right > x + bounds.size.width) x = right - bounds.size.width;
        if (left < x) x = left;
        x = MAX(0, MIN(x, contentWidth - bounds.size.width));
    }
    if (x != bounds.origin.x) {
        bounds.origin.x = x;
        self.bounds = bounds;
    }
}

/// Sizes the buttons to their titles. When they don't all fit, the padding
/// around the titles shrinks first; only past that does the row scroll.
- (void)layoutButtons {
    CGFloat available = self.bounds.size.width;
    if (available == _laidOutWidth) return;
    _laidOutWidth = available;
    NSMutableArray *textWidths = [NSMutableArray array];
    CGFloat total = 0;
    for (UIView *button in _buttons) {
        UILabel *label = (UILabel *)[button viewWithTag:1];
        CGFloat w = ceil([label sizeThatFits:CGSizeMake(1000, kButtonHeight)].width);
        [textWidths addObject:@(w)];
        total += w;
    }
    CGFloat count = _buttons.count;
    CGFloat padding = 72;
    if (available > 0 && count > 0) {
        CGFloat room = available - 2 * kButtonPad - (count - 1) * kButtonGap - total;
        padding = MAX(36, MIN(72, floor(room / count)));
    }
    CGFloat x = kButtonPad;
    for (NSUInteger i = 0; i < _buttons.count; i++) {
        UIView *button = _buttons[i];
        CGAffineTransform t = button.transform;
        button.transform = CGAffineTransformIdentity;
        CGFloat width = MAX([textWidths[i] doubleValue] + padding, padding < 72 ? 0 : 200);
        button.frame = CGRectMake(x, 6, width, kButtonHeight);
        [button viewWithTag:1].frame = button.bounds;
        button.transform = t;
        x += width + kButtonGap;
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutButtons];
    [self scrollToFocused];
}

- (BOOL)moveBy:(NSInteger)delta {
    NSInteger next = _focusedIndex + delta;
    if (next < 0 || next >= (NSInteger)_buttons.count) {
        return NO;
    }
    _focusedIndex = next;
    [self updateFocusAnimated:YES];
    return YES;
}

@end

// ------------------------------------------------------------------ backdrop

/// Darkens the left side so text stays readable, baked into the bitmap: one
/// opaque full-screen layer instead of an image plus a gradient layer on top.
static UIImage *JFShadedBackdrop(UIImage *image) {
    CGSize size = CGSizeMake(CGImageGetWidth(image.CGImage), CGImageGetHeight(image.CGImage));
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, size.width, size.height, 8, 0, space,
                                             kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
    if (!ctx) {
        CGColorSpaceRelease(space);
        return image;
    }
    CGContextDrawImage(ctx, CGRectMake(0, 0, size.width, size.height), image.CGImage);
    CGFloat r, g, b, a;
    [[JFTheme backgroundColor] getRed:&r green:&g blue:&b alpha:&a];
    CGFloat components[] = {r, g, b, 0.97,  r, g, b, 0.80,  r, g, b, 0.55};
    CGFloat locations[] = {0, 0.5, 1};
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, locations, 3);
    CGContextDrawLinearGradient(ctx, gradient, CGPointZero, CGPointMake(size.width, 0), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
    CGImageRef shaded = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    UIImage *result = [UIImage imageWithCGImage:shaded];
    CGImageRelease(shaded);
    return result;
}

@implementation JFBackdropView {
    UIImageView *_imageView;
    NSString *_pendingId;
    NSURL *_shownURL;
    NSCache *_shadedCache;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [JFTheme backgroundColor];
        _shadedCache = [[NSCache alloc] init];
        _shadedCache.countLimit = 6;
    }
    return self;
}

- (void)showItem:(JFItem *)item {
    if (!item) {
        return;
    }
    NSString *itemId = item.itemId;
    _pendingId = itemId;
    // Wait until focus rests: no downloads or cross-fades while moving.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (![self->_pendingId isEqualToString:itemId]) {
            return;  // focus moved on
        }
        // Half resolution is plenty under the shade and halves memory and decode time.
        NSURL *url = [item imageURLForShape:JFImageShapeBackdrop width:960 height:540];
        if (!url || [url isEqual:self->_shownURL]) {
            return;
        }
        self->_shownURL = url;
        UIImage *cached = [self->_shadedCache objectForKey:url];
        if (cached) {
            [self crossFadeTo:cached];
            return;
        }
        [[JFImageLoader shared] loadURL:url size:CGSizeMake(960, 540) cornerRadius:0 completion:^(UIImage *image) {
            if (!image || ![url isEqual:self->_shownURL]) {
                return;
            }
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
                UIImage *shaded = JFShadedBackdrop(image);
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self->_shadedCache setObject:shaded forKey:url];
                    if ([url isEqual:self->_shownURL]) {
                        [self crossFadeTo:shaded];
                    }
                });
            });
        }];
    });
}

- (void)crossFadeTo:(UIImage *)image {
    UIImageView *next = [[UIImageView alloc] initWithFrame:self.bounds];
    next.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    next.contentMode = UIViewContentModeScaleToFill;
    next.opaque = YES;
    next.image = image;
    next.alpha = 0;
    [self addSubview:next];
    UIImageView *previous = _imageView;
    _imageView = next;
    [UIView animateWithDuration:0.4 animations:^{
        next.alpha = 1;
    } completion:^(BOOL finished) {
        [previous removeFromSuperview];
        // The opaque image covers everything: skip drawing the background too.
        self.backgroundColor = nil;
    }];
}

@end

// ------------------------------------------------------------------ status

@implementation JFStatusView {
    UIActivityIndicatorView *_spinner;
    UILabel *_label;
    UILabel *_hint;
    void (^_retry)(void);
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
        [self addSubview:_spinner];
        _label = [[UILabel alloc] init];
        _label.font = [JFTheme fontOfSize:32 weight:JFFontWeightRegular];
        _label.textColor = [JFTheme secondaryTextColor];
        _label.textAlignment = NSTextAlignmentCenter;
        _label.numberOfLines = 0;
        _label.backgroundColor = [UIColor clearColor];
        [self addSubview:_label];
        _hint = [[UILabel alloc] init];
        _hint.font = [JFTheme fontOfSize:26 weight:JFFontWeightRegular];
        _hint.textColor = [JFTheme secondaryTextColor];
        _hint.textAlignment = NSTextAlignmentCenter;
        _hint.backgroundColor = [UIColor clearColor];
        _hint.text = @"Press Select to try again";
        _hint.hidden = YES;
        [self addSubview:_hint];
        self.hidden = YES;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _spinner.center = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b) - 50);
    _label.frame = CGRectMake(b.size.width * 0.15, CGRectGetMidY(b) - 10, b.size.width * 0.7, 120);
    _hint.frame = CGRectMake(b.size.width * 0.15, CGRectGetMaxY(_label.frame) + 20, b.size.width * 0.7, 36);
}

- (void)showLoading:(NSString *)message {
    _retry = nil;
    _hint.hidden = YES;
    self.hidden = NO;
    _label.text = message;
    [_spinner startAnimating];
}

- (void)showMessage:(NSString *)message {
    _retry = nil;
    _hint.hidden = YES;
    self.hidden = NO;
    _label.text = message;
    [_spinner stopAnimating];
}

- (void)showError:(NSString *)message retry:(void (^)(void))retry {
    [self showMessage:message];
    _retry = [retry copy];
    _hint.hidden = !retry;
}

- (BOOL)isShowingError {
    return !self.hidden && _retry != nil;
}

- (BOOL)handleButton:(JFRemoteButton)button {
    if (!self.isShowingError || (button != JFRemoteButtonSelect && button != JFRemoteButtonPlayPause)) return NO;
    void (^retry)(void) = _retry;
    retry();
    return YES;
}

- (void)hide {
    _retry = nil;
    _hint.hidden = YES;
    self.hidden = YES;
    [_spinner stopAnimating];
}

@end

// ------------------------------------------------------------------ option panel

static const CGFloat kPanelWidth = 780;
static const CGFloat kPanelListTop = 160;
static const CGFloat kRowHeight = 66;
static const CGFloat kHeaderHeight = 84;

@implementation JFOptionPanel {
    UILabel *_titleLabel;
    UILabel *_hintLabel;
    UIView *_list;       // clips the rows
    UIView *_highlight;  // white bar behind the focused row
    NSMutableArray *_rows;  // @{section, option, label, dot}: selectable rows only
    NSInteger _focus;
}

- (instancetype)initWithTitle:(NSString *)title {
    if ((self = [super initWithFrame:CGRectZero])) {
        UIColor *bg = [JFTheme backgroundColor];
        self.backgroundColor = bg;  // opaque: nothing shows through, and no blending
        _titleLabel = [[UILabel alloc] init];
        _titleLabel.text = title;
        _titleLabel.font = [JFTheme fontOfSize:46 weight:JFFontWeightBold];
        _titleLabel.textColor = [JFTheme primaryTextColor];
        _titleLabel.backgroundColor = [UIColor clearColor];
        [self addSubview:_titleLabel];
        _hintLabel = [[UILabel alloc] init];
        _hintLabel.text = @"Select to choose · Menu to close";
        _hintLabel.font = [JFTheme fontOfSize:24 weight:JFFontWeightRegular];
        _hintLabel.textColor = [JFTheme secondaryTextColor];
        _hintLabel.backgroundColor = [UIColor clearColor];
        [self addSubview:_hintLabel];
        _list = [[UIView alloc] init];
        _list.clipsToBounds = YES;
        [self addSubview:_list];
        _highlight = [[UIView alloc] init];
        _highlight.backgroundColor = [UIColor whiteColor];
        _highlight.layer.cornerRadius = 10;
        [_list addSubview:_highlight];
        _rows = [NSMutableArray array];
    }
    return self;
}

- (UILabel *)rowLabel:(NSString *)text font:(UIFont *)font color:(UIColor *)color frame:(CGRect)frame {
    UILabel *label = [[UILabel alloc] initWithFrame:frame];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.backgroundColor = [UIColor clearColor];
    [_list addSubview:label];
    return label;
}

- (void)setSections:(NSArray *)sections {
    _sections = [sections copy];
    for (NSDictionary *row in _rows) {
        [row[@"label"] removeFromSuperview];
        [row[@"dot"] removeFromSuperview];
    }
    for (UIView *view in [_list.subviews copy]) {
        if (view != _highlight) [view removeFromSuperview];
    }
    [_rows removeAllObjects];
    CGFloat y = 0, x = 56, w = kPanelWidth - 2 * x;
    UIFont *headerFont = [JFTheme fontOfSize:28 weight:JFFontWeightMedium];
    UIFont *optionFont = [JFTheme fontOfSize:32 weight:JFFontWeightRegular];
    _focus = -1;
    for (NSUInteger s = 0; s < _sections.count; s++) {
        NSDictionary *section = _sections[s];
        if (s > 0) y += 18;
        [self rowLabel:[section[@"title"] uppercaseString] font:headerFont color:[JFTheme secondaryTextColor]
                 frame:CGRectMake(x, y + 30, w, 40)];
        y += kHeaderHeight;
        NSArray *options = section[@"options"];
        NSInteger selected = [section[@"selected"] integerValue];
        for (NSUInteger o = 0; o < options.count; o++) {
            UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(x, y + (kRowHeight - 14) / 2, 14, 14)];
            dot.backgroundColor = [JFTheme accentColor];
            dot.layer.cornerRadius = 7;
            dot.hidden = (NSInteger)o != selected;
            [_list addSubview:dot];
            UILabel *label = [self rowLabel:options[o] font:optionFont color:[JFTheme primaryTextColor]
                                      frame:CGRectMake(x + 34, y, w - 34, kRowHeight)];
            if (_focus < 0 && (NSInteger)o == selected) _focus = _rows.count;
            [_rows addObject:@{@"section": @(s), @"option": @(o), @"label": label, @"dot": dot}];
            y += kRowHeight;
        }
    }
    _list.tag = (NSInteger)y;  // content height
    if (_focus < 0) _focus = 0;
    [self updateFocusAnimated:NO];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    _titleLabel.frame = CGRectMake(56, 64, b.size.width - 112, 60);
    _hintLabel.frame = CGRectMake(56, b.size.height - 70, b.size.width - 112, 34);
    CGRect list = CGRectMake(0, kPanelListTop, b.size.width, b.size.height - kPanelListTop - 90);
    _list.frame = list;
    [self updateFocusAnimated:NO];
}

- (void)updateFocusAnimated:(BOOL)animated {
    if (_focus < 0 || _focus >= (NSInteger)_rows.count) {
        _highlight.hidden = YES;
        return;
    }
    _highlight.hidden = NO;
    UILabel *focused = _rows[_focus][@"label"];
    for (NSDictionary *row in _rows) {
        UILabel *label = row[@"label"];
        UIColor *color = label == focused ? [UIColor colorWithWhite:0.08 alpha:1] : [JFTheme primaryTextColor];
        if (![label.textColor isEqual:color]) label.textColor = color;
    }
    CGRect highlight = CGRectMake(30, focused.frame.origin.y + 4, kPanelWidth - 60, kRowHeight - 8);
    // Keep the focused row in the middle of the list where possible.
    CGRect bounds = _list.bounds;
    CGFloat contentHeight = _list.tag;
    CGFloat y = CGRectGetMidY(focused.frame) - bounds.size.height / 2;
    y = MAX(0, MIN(y, contentHeight - bounds.size.height));
    if (_focus == 0) y = 0;  // show the first section header
    bounds.origin.y = MAX(0, y);
    void (^changes)(void) = ^{
        self->_highlight.frame = highlight;
        self->_list.bounds = bounds;
    };
    if (animated) {
        [UIView animateWithDuration:0.12 animations:changes];
    } else {
        changes();
    }
}

- (void)presentInView:(UIView *)parent {
    CGRect b = parent.bounds;
    self.frame = CGRectMake(b.size.width - kPanelWidth, 0, kPanelWidth, b.size.height);
    self.transform = CGAffineTransformMakeTranslation(kPanelWidth, 0);
    [parent addSubview:self];
    _presented = YES;
    [self layoutIfNeeded];
    [UIView animateWithDuration:0.25 animations:^{
        self.transform = CGAffineTransformIdentity;
    }];
}

- (void)dismiss {
    if (!_presented) return;
    _presented = NO;
    [UIView animateWithDuration:0.2 animations:^{
        self.transform = CGAffineTransformMakeTranslation(kPanelWidth, 0);
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
    }];
    if (_onClose) _onClose();
}

- (BOOL)handleButton:(JFRemoteButton)button {
    switch (button) {
        case JFRemoteButtonUp:
        case JFRemoteButtonDown: {
            NSInteger next = _focus + (button == JFRemoteButtonUp ? -1 : 1);
            if (next >= 0 && next < (NSInteger)_rows.count) {
                _focus = next;
                [self updateFocusAnimated:YES];
            }
            return YES;
        }
        case JFRemoteButtonSelect:
        case JFRemoteButtonPlayPause: {
            if (_focus < 0 || _focus >= (NSInteger)_rows.count) return YES;
            NSDictionary *chosen = _rows[_focus];
            for (NSDictionary *row in _rows) {
                if ([row[@"section"] isEqual:chosen[@"section"]]) {
                    [row[@"dot"] setHidden:row != chosen];
                }
            }
            if (_onSelect) _onSelect([chosen[@"section"] integerValue], [chosen[@"option"] integerValue]);
            return YES;
        }
        case JFRemoteButtonMenu:
        case JFRemoteButtonLeft:
            [self dismiss];
            return YES;
        default:
            return YES;
    }
}

@end
