#import "JFShelfView.h"
#import "JFTileView.h"
#import "JFTheme.h"

static const CGFloat kTitleHeight = 50;
static const CGFloat kTitleGap = 22;
static const CGFloat kTileGap = 40;
static const CGFloat kBottomPadding = 40;

@implementation JFShelfView {
    UILabel *_titleLabel;
    UIView *_strip;
    NSMutableArray *_tiles;
    CGFloat _offset;
}

+ (CGFloat)heightForShape:(JFImageShape)shape {
    return kTitleHeight + kTitleGap + [JFTileView sizeForShape:shape].height + kBottomPadding;
}

- (instancetype)initWithTitle:(NSString *)title shape:(JFImageShape)shape {
    if ((self = [super initWithFrame:CGRectMake(0, 0, 1920, [JFShelfView heightForShape:shape])])) {
        _shape = shape;
        _horizontalInset = 90;
        _tiles = [NSMutableArray array];
        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [JFTheme fontOfSize:34 weight:JFFontWeightMedium];
        _titleLabel.backgroundColor = [UIColor clearColor];
        [self addSubview:_titleLabel];
        _strip = [[UIView alloc] init];
        [self addSubview:_strip];
        self.title = title;
        self.active = NO;
    }
    return self;
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    _titleLabel.text = title;
}

- (void)setActive:(BOOL)active {
    _active = active;
    _titleLabel.textColor = active ? [JFTheme primaryTextColor] : [JFTheme secondaryTextColor];
    [self updateFocusAnimated:YES];
}

- (JFItem *)focusedItem {
    return _focusedIndex < (NSInteger)_items.count ? _items[_focusedIndex] : nil;
}

- (void)setShowsSeriesTitle:(BOOL)showsSeriesTitle {
    _showsSeriesTitle = showsSeriesTitle;
    for (JFTileView *tile in _tiles) {
        tile.showsSeriesTitle = showsSeriesTitle;
    }
}

- (void)setItems:(NSArray *)items {
    NSString *focusedId = self.focusedItem.itemId;
    _items = [items copy];
    _focusedIndex = 0;
    for (NSUInteger i = 0; i < _items.count; i++) {
        if ([[_items[i] itemId] isEqualToString:focusedId]) {
            _focusedIndex = i;
            break;
        }
    }
    while (_tiles.count < _items.count) {
        JFTileView *tile = [[JFTileView alloc] initWithShape:_shape];
        tile.showsSeriesTitle = _showsSeriesTitle;
        [_strip addSubview:tile];
        [_tiles addObject:tile];
    }
    while (_tiles.count > _items.count) {
        [_tiles.lastObject removeFromSuperview];
        [_tiles removeLastObject];
    }
    for (NSUInteger i = 0; i < _items.count; i++) {
        [_tiles[i] setItem:_items[i]];
    }
    [self setNeedsLayout];
    [self layoutIfNeeded];
    [self scrollToFocusAnimated:NO];
    [self updateFocusAnimated:NO];
}

- (CGFloat)tileX:(NSInteger)index {
    return _horizontalInset + index * ([JFTileView sizeForShape:_shape].width + kTileGap);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize tile = [JFTileView sizeForShape:_shape];
    _titleLabel.frame = CGRectMake(_horizontalInset, 0, self.bounds.size.width - 2 * _horizontalInset, kTitleHeight);
    _strip.frame = CGRectMake(0, kTitleHeight + kTitleGap, self.bounds.size.width, tile.height);
    _strip.bounds = CGRectMake(_offset, 0, self.bounds.size.width, tile.height);
    for (NSUInteger i = 0; i < _tiles.count; i++) {
        JFTileView *view = _tiles[i];
        CGAffineTransform t = view.transform;
        view.transform = CGAffineTransformIdentity;
        view.frame = CGRectMake([self tileX:i], 0, tile.width, tile.height);
        view.transform = t;
    }
    [self loadVisibleImages];
}

- (void)loadVisibleImages {
    CGFloat width = self.bounds.size.width, tileW = [JFTileView sizeForShape:_shape].width;
    for (NSUInteger i = 0; i < _tiles.count; i++) {
        CGFloat x = [self tileX:i] - _offset;
        if (x + tileW > -width * 0.5 && x < width * 1.5) {
            [_tiles[i] loadImage];
        }
    }
}

- (void)scrollToFocusAnimated:(BOOL)animated {
    if (!_items.count) {
        return;
    }
    CGFloat width = self.bounds.size.width, tileW = [JFTileView sizeForShape:_shape].width;
    CGFloat step = tileW + kTileGap;
    CGFloat x = [self tileX:_focusedIndex];
    // Keep a peek of the neighbouring tile on the side we are moving towards.
    CGFloat minVisible = x - (_focusedIndex > 0 ? step * 0.35 : 0);
    CGFloat maxVisible = x + tileW + (_focusedIndex + 1 < (NSInteger)_items.count ? step * 0.35 : 0);
    CGFloat offset = _offset;
    if (minVisible - offset < _horizontalInset) {
        offset = minVisible - _horizontalInset;
    } else if (maxVisible - offset > width - _horizontalInset) {
        offset = maxVisible - (width - _horizontalInset);
    }
    CGFloat contentEnd = [self tileX:_items.count - 1] + tileW + _horizontalInset;
    offset = MAX(0, MIN(offset, MAX(0, contentEnd - width)));
    if (offset == _offset) {
        return;
    }
    _offset = offset;
    [self loadVisibleImages];
    void (^changes)(void) = ^{
        CGRect b = self->_strip.bounds;
        b.origin.x = offset;
        self->_strip.bounds = b;
    };
    if (animated) {
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState |
                                                       UIViewAnimationOptionCurveEaseOut
                         animations:changes completion:nil];
    } else {
        changes();
    }
}

- (void)updateFocusAnimated:(BOOL)animated {
    for (NSUInteger i = 0; i < _tiles.count; i++) {
        JFTileView *tile = _tiles[i];
        BOOL focused = _active && (NSInteger)i == _focusedIndex;
        if (tile.highlighted != focused) {
            [tile setHighlighted:focused animated:animated];
        }
    }
}

- (BOOL)moveBy:(NSInteger)delta {
    NSInteger next = _focusedIndex + delta;
    if (next < 0 || next >= (NSInteger)_items.count) {
        return NO;
    }
    _focusedIndex = next;
    [self updateFocusAnimated:YES];
    [self scrollToFocusAnimated:YES];
    return YES;
}

@end
