#import "JFGridView.h"
#import "JFTileView.h"

static const CGFloat kColumnGap = 40;
static const CGFloat kRowGap = 46;
static const CGFloat kTopPadding = 36;     // room for the focused tile to grow
static const CGFloat kSideInset = 90;

@implementation JFGridView {
    NSMutableDictionary *_visible;  // @(index) -> JFTileView
    NSMutableArray *_pool;
    CGFloat _offset;
}

- (instancetype)initWithShape:(JFImageShape)shape {
    if ((self = [super initWithFrame:CGRectMake(0, 0, 1920, 800)])) {
        _shape = shape;
        _visible = [NSMutableDictionary dictionary];
        _pool = [NSMutableArray array];
        self.clipsToBounds = YES;
    }
    return self;
}

- (NSInteger)columns {
    CGFloat tileW = [JFTileView sizeForShape:_shape].width;
    return MAX(1, (NSInteger)floor((self.bounds.size.width - 2 * kSideInset + kColumnGap) / (tileW + kColumnGap)));
}

- (CGFloat)rowHeight {
    return [JFTileView sizeForShape:_shape].height + kRowGap;
}

- (CGRect)frameForIndex:(NSInteger)index {
    CGSize tile = [JFTileView sizeForShape:_shape];
    NSInteger columns = self.columns;
    CGFloat gridWidth = columns * tile.width + (columns - 1) * kColumnGap;
    CGFloat x0 = floor((self.bounds.size.width - gridWidth) / 2);
    return CGRectMake(x0 + (index % columns) * (tile.width + kColumnGap),
                      kTopPadding + (index / columns) * self.rowHeight, tile.width, tile.height);
}

- (void)setCount:(NSInteger)count {
    _count = count;
    _focusedIndex = MIN(_focusedIndex, MAX(0, count - 1));
    [self reloadVisible];
}

- (void)setShowsSeriesTitle:(BOOL)showsSeriesTitle {
    _showsSeriesTitle = showsSeriesTitle;
    for (JFTileView *tile in _visible.allValues) {
        tile.showsSeriesTitle = showsSeriesTitle;
    }
}

- (void)setActive:(BOOL)active {
    _active = active;
    [self updateFocusAnimated:YES];
}

- (void)setFocusedIndex:(NSInteger)focusedIndex {
    _focusedIndex = MAX(0, MIN(focusedIndex, _count - 1));
    [self scrollToFocusAnimated:NO];
    [self updateFocusAnimated:NO];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self scrollToFocusAnimated:NO];
    [self refreshTilesForOffset:_offset];
}

/// Creates/reuses tiles for the rows around `offset` and recycles the rest.
- (void)refreshTilesForOffset:(CGFloat)offset {
    if (_count <= 0) {
        for (JFTileView *tile in _visible.allValues) {
            tile.hidden = YES;
            [_pool addObject:tile];
        }
        [_visible removeAllObjects];
        return;
    }
    NSInteger columns = self.columns;
    CGFloat rowH = self.rowHeight;
    NSInteger firstRow = MAX(0, (NSInteger)floor((MIN(offset, _offset) - kTopPadding) / rowH) - 1);
    NSInteger lastRow = (NSInteger)floor((MAX(offset, _offset) + self.bounds.size.height) / rowH) + 1;
    NSInteger first = firstRow * columns;
    NSInteger last = MIN(_count - 1, (lastRow + 1) * columns - 1);

    for (NSNumber *key in _visible.allKeys) {
        NSInteger index = key.integerValue;
        if (index < first || index > last) {
            JFTileView *tile = _visible[key];
            tile.hidden = YES;
            [_pool addObject:tile];
            [_visible removeObjectForKey:key];
        }
    }
    for (NSInteger index = first; index <= last; index++) {
        JFTileView *tile = _visible[@(index)];
        if (!tile) {
            tile = _pool.lastObject;
            if (tile) {
                [_pool removeLastObject];
            } else {
                tile = [[JFTileView alloc] initWithShape:_shape];
                [self addSubview:tile];
            }
            tile.hidden = NO;
            tile.showsSeriesTitle = _showsSeriesTitle;
            tile.item = nil;
            _visible[@(index)] = tile;
            [tile setHighlighted:NO animated:NO];
            tile.transform = CGAffineTransformIdentity;
            tile.frame = [self frameForIndex:index];
        }
        JFItem *item = _itemAtIndex ? _itemAtIndex(index) : nil;
        if (!item && _needsIndex) {
            _needsIndex(index);
        }
        if (tile.item != item) {
            tile.item = item;
        }
        [tile loadImage];
        BOOL focused = _active && index == _focusedIndex;
        if (tile.highlighted != focused) {
            [tile setHighlighted:focused animated:NO];
        }
    }
}

- (void)reloadVisible {
    [self refreshTilesForOffset:_offset];
}

- (void)scrollToFocusAnimated:(BOOL)animated {
    NSInteger columns = self.columns;
    CGFloat rowH = self.rowHeight;
    NSInteger row = _focusedIndex / columns;
    NSInteger rows = (_count + columns - 1) / columns;
    CGFloat contentHeight = kTopPadding + rows * rowH;
    // The focused row sits at the top, with a sliver of the previous row above it.
    CGFloat offset = row > 0 ? row * rowH - rowH * 0.25 : 0;
    offset = MAX(0, MIN(offset, contentHeight - self.bounds.size.height + kRowGap));
    offset = MAX(0, offset);
    if (offset == _offset) {
        return;
    }
    [self refreshTilesForOffset:offset];  // tiles for both old and new positions exist during the animation
    _offset = offset;
    void (^changes)(void) = ^{
        CGRect b = self.bounds;
        b.origin.y = offset;
        self.bounds = b;
    };
    if (animated) {
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState |
                                                       UIViewAnimationOptionCurveEaseOut
                         animations:changes completion:^(BOOL finished) {
            if (finished) [self refreshTilesForOffset:self->_offset];
        }];
    } else {
        changes();
        [self refreshTilesForOffset:offset];
    }
}

- (void)updateFocusAnimated:(BOOL)animated {
    [_visible enumerateKeysAndObjectsUsingBlock:^(NSNumber *key, JFTileView *tile, BOOL *stop) {
        BOOL focused = self->_active && key.integerValue == self->_focusedIndex;
        if (tile.highlighted != focused) {
            [tile setHighlighted:focused animated:animated];
        }
    }];
}

- (BOOL)moveTo:(NSInteger)index {
    if (index < 0 || index >= _count || index == _focusedIndex) {
        return NO;
    }
    _focusedIndex = index;
    [self scrollToFocusAnimated:YES];
    [self updateFocusAnimated:YES];
    return YES;
}

- (BOOL)moveRows:(NSInteger)delta {
    NSInteger columns = self.columns;
    NSInteger target = _focusedIndex + delta * columns;
    if (delta > 0 && target >= _count) {
        // Moving down into a shorter last row: land on its last item.
        NSInteger lastRow = (_count - 1) / columns;
        if (_focusedIndex / columns < lastRow) {
            target = _count - 1;
        }
    }
    return [self moveTo:target];
}

- (BOOL)moveColumns:(NSInteger)delta {
    // Left/right wrap into the neighbouring row, like the Apple TV's own grids.
    return [self moveTo:_focusedIndex + delta];
}

@end
