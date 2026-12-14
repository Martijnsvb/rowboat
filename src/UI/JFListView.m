#import "JFListView.h"
#import "JFTheme.h"

@implementation JFListRow
+ (instancetype)rowWithTitle:(NSString *)title detail:(NSString *)detail value:(NSString *)value {
    JFListRow *row = [[JFListRow alloc] init];
    row.title = title;
    row.detail = detail;
    row.value = value;
    return row;
}
@end

@interface JFListRowView : UIView
@property (nonatomic, strong) UILabel *title;
@property (nonatomic, strong) UILabel *detail;
@property (nonatomic, strong) UILabel *value;
@end

@implementation JFListRowView
@end

static const CGFloat kRowGap = 14;

@implementation JFListView {
    NSMutableArray *_views;
    UIView *_content;
    UIView *_highlight;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = YES;  // rectangular: cheap
        _content = [[UIView alloc] init];
        [self addSubview:_content];
        _highlight = [[UIView alloc] init];
        _highlight.backgroundColor = [UIColor whiteColor];
        _highlight.layer.cornerRadius = 12;
        [_content addSubview:_highlight];
        _views = [NSMutableArray array];
    }
    return self;
}

- (UILabel *)label:(CGFloat)size weight:(JFFontWeight)weight in:(UIView *)parent {
    UILabel *label = [[UILabel alloc] init];
    label.font = [JFTheme fontOfSize:size weight:weight];
    label.backgroundColor = [UIColor clearColor];
    [parent addSubview:label];
    return label;
}

- (CGFloat)heightOfRow:(JFListRow *)row {
    if (!row.detail.length) return 88;
    return [row.detail rangeOfString:@"\n"].location == NSNotFound ? 116 : 146;
}

- (void)setRows:(NSArray *)rows {
    _rows = [rows copy];
    for (UIView *view in _views) [view removeFromSuperview];
    [_views removeAllObjects];
    for (NSUInteger i = 0; i < _rows.count; i++) {
        JFListRowView *view = [[JFListRowView alloc] init];
        view.backgroundColor = [UIColor clearColor];
        view.title = [self label:34 weight:JFFontWeightMedium in:view];
        view.value = [self label:34 weight:JFFontWeightMedium in:view];
        view.value.textAlignment = NSTextAlignmentRight;
        view.detail = [self label:24 weight:JFFontWeightRegular in:view];
        view.detail.numberOfLines = 2;
        [_content addSubview:view];
        [_views addObject:view];
    }
    _focus = MAX(0, MIN(_focus, (NSInteger)_rows.count - 1));
    [self setNeedsLayout];
    [self layoutIfNeeded];
    [self refresh];
}

- (JFListRow *)focusedRow {
    return _focus >= 0 && _focus < (NSInteger)_rows.count ? _rows[_focus] : nil;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, y = 0;
    for (NSUInteger i = 0; i < _rows.count; i++) {
        JFListRow *row = _rows[i];
        JFListRowView *view = _views[i];
        CGFloat h = [self heightOfRow:row];
        view.frame = CGRectMake(0, y, w, h);
        CGFloat valueWidth = row.value.length ? 520 : 0;
        CGFloat top = row.detail.length ? 14 : (h - 44) / 2;
        view.title.frame = CGRectMake(30, top, w - 60 - valueWidth, 44);
        view.value.frame = CGRectMake(w - 30 - valueWidth, top, valueWidth, 44);
        view.detail.frame = CGRectMake(30, top + 50, w - 60, h - top - 60);
        y += h + kRowGap;
    }
    _content.frame = CGRectMake(0, 0, w, MAX(y, self.bounds.size.height));
    [self refresh];
}

- (void)refresh {
    for (NSUInteger i = 0; i < _rows.count; i++) {
        JFListRow *row = _rows[i];
        JFListRowView *view = _views[i];
        BOOL focused = (NSInteger)i == _focus;
        view.title.text = row.title;
        view.detail.text = row.detail;
        view.value.text = row.value;
        view.title.textColor = focused ? [UIColor blackColor] : [JFTheme primaryTextColor];
        view.detail.textColor = focused ? [UIColor colorWithWhite:0.25 alpha:1] : [JFTheme secondaryTextColor];
        view.value.textColor = focused ? [UIColor blackColor]
                                       : (row.valueHighlighted ? [JFTheme accentColor] : [JFTheme secondaryTextColor]);
    }
    _highlight.hidden = !self.focusedRow;
    if (self.focusedRow) {
        UIView *view = _views[_focus];
        _highlight.frame = view.frame;
        // Keep the focused row in view.
        CGRect b = self.bounds;
        CGFloat top = b.origin.y;
        if (CGRectGetMaxY(view.frame) > top + b.size.height) top = CGRectGetMaxY(view.frame) - b.size.height;
        if (view.frame.origin.y < top) top = view.frame.origin.y;
        if (top != b.origin.y) {
            b.origin.y = top;
            self.bounds = b;
        }
    }
}

- (BOOL)moveFocus:(NSInteger)delta {
    NSInteger next = _focus + delta;
    if (next < 0 || next >= (NSInteger)_rows.count) return NO;
    _focus = next;
    [self refresh];
    return YES;
}

@end
