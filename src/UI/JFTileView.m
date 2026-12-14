#import "JFTileView.h"
#import "JFImageLoader.h"
#import "JFTheme.h"

static const CGFloat kFocusScale = 1.1;
static const CGFloat kTitleHeight = 36;
static const CGFloat kSubtitleHeight = 30;
static const CGFloat kTextGap = 14;
static const CGFloat kCornerRadius = 8;

// Performance on the A5: no view here clips or masks. Rounded corners come from
// the bitmap (JFImageLoader) and from cornerRadius on plain background colours,
// neither of which needs an offscreen render pass.

@implementation JFTileView {
    UIView *_frameView;
    UIImageView *_imageView;
    UILabel *_placeholder;
    UIView *_progressTrack;
    UIView *_progressFill;
    UIView *_badge;
    UILabel *_badgeLabel;
    UIView *_checkView;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    BOOL _imageRequested;
}

+ (CGSize)imageSizeForShape:(JFImageShape)shape {
    return shape == JFImageShapePoster ? CGSizeMake(220, 330) : CGSizeMake(384, 216);
}

+ (CGSize)sizeForShape:(JFImageShape)shape {
    CGSize image = [self imageSizeForShape:shape];
    return CGSizeMake(image.width, image.height + kTextGap + kTitleHeight + kSubtitleHeight);
}

- (instancetype)initWithShape:(JFImageShape)shape {
    CGSize size = [JFTileView sizeForShape:shape];
    if ((self = [super initWithFrame:CGRectMake(0, 0, size.width, size.height)])) {
        _shape = shape;
        CGSize imageSize = [JFTileView imageSizeForShape:shape];

        _frameView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, imageSize.width, imageSize.height)];
        _frameView.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
        _frameView.layer.cornerRadius = kCornerRadius;
        _frameView.layer.borderColor = [UIColor whiteColor].CGColor;
        [self addSubview:_frameView];

        _placeholder = [[UILabel alloc] initWithFrame:CGRectInset(_frameView.bounds, 16, 16)];
        _placeholder.font = [JFTheme fontOfSize:26 weight:JFFontWeightMedium];
        _placeholder.textColor = [UIColor colorWithWhite:0.6 alpha:1];
        _placeholder.textAlignment = NSTextAlignmentCenter;
        _placeholder.numberOfLines = 4;
        _placeholder.backgroundColor = [UIColor clearColor];
        [_frameView addSubview:_placeholder];

        _imageView = [[UIImageView alloc] initWithFrame:_frameView.bounds];
        _imageView.contentMode = UIViewContentModeScaleToFill;  // already cropped to size
        [_frameView addSubview:_imageView];

        _progressTrack = [[UIView alloc] initWithFrame:CGRectMake(12, imageSize.height - 18, imageSize.width - 24, 6)];
        _progressTrack.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
        _progressTrack.layer.cornerRadius = 3;
        [_frameView addSubview:_progressTrack];
        _progressFill = [[UIView alloc] init];
        _progressFill.backgroundColor = [JFTheme accentColor];
        _progressFill.layer.cornerRadius = 3;
        [_progressTrack addSubview:_progressFill];

        _badge = [[UIView alloc] init];
        _badge.backgroundColor = [JFTheme accentColor];
        _badge.layer.cornerRadius = 18;
        [_frameView addSubview:_badge];
        _badgeLabel = [[UILabel alloc] init];
        _badgeLabel.font = [JFTheme fontOfSize:22 weight:JFFontWeightBold];
        _badgeLabel.textColor = [UIColor whiteColor];
        _badgeLabel.backgroundColor = [UIColor clearColor];
        _badgeLabel.textAlignment = NSTextAlignmentCenter;
        [_badge addSubview:_badgeLabel];

        // Drawn, not a ✓ character: the Apple TV's fonts may not have that glyph.
        _checkView = [[UIView alloc] initWithFrame:CGRectMake(imageSize.width - 48, 12, 36, 36)];
        _checkView.backgroundColor = [JFTheme accentColor];
        _checkView.layer.cornerRadius = 18;
        CAShapeLayer *check = [CAShapeLayer layer];
        UIBezierPath *path = [UIBezierPath bezierPath];
        [path moveToPoint:CGPointMake(10, 18.5)];
        [path addLineToPoint:CGPointMake(15.5, 24)];
        [path addLineToPoint:CGPointMake(26, 12.5)];
        check.path = path.CGPath;
        check.strokeColor = [UIColor whiteColor].CGColor;
        check.fillColor = nil;
        check.lineWidth = 3.5;
        check.lineCap = kCALineCapRound;
        check.lineJoin = kCALineJoinRound;
        [_checkView.layer addSublayer:check];
        [_frameView addSubview:_checkView];

        CGFloat y = imageSize.height + kTextGap;
        _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, y, imageSize.width, kTitleHeight)];
        _titleLabel.font = [JFTheme fontOfSize:26 weight:JFFontWeightMedium];
        _titleLabel.backgroundColor = [UIColor clearColor];
        _titleLabel.textColor = [JFTheme primaryTextColor];
        [self addSubview:_titleLabel];
        _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, y + kTitleHeight, imageSize.width, kSubtitleHeight)];
        _subtitleLabel.font = [JFTheme fontOfSize:22 weight:JFFontWeightRegular];
        _subtitleLabel.textColor = [JFTheme secondaryTextColor];
        _subtitleLabel.backgroundColor = [UIColor clearColor];
        [self addSubview:_subtitleLabel];

        [self setHighlighted:NO animated:NO];
        self.item = nil;
    }
    return self;
}

- (void)setItem:(JFItem *)item {
    _item = item;
    _imageRequested = NO;
    [_imageView jf_setImageURL:nil size:CGSizeZero cornerRadius:0 shown:nil];
    _placeholder.text = item.name;
    _placeholder.hidden = NO;

    if (_showsSeriesTitle && item.seriesName) {
        _titleLabel.text = item.seriesName;
        _subtitleLabel.text = item.episodeCode ? [NSString stringWithFormat:@"%@ · %@", item.episodeCode, item.name] : item.name;
    } else if ([item.type isEqualToString:@"Episode"]) {
        _titleLabel.text = item.indexNumber != NSNotFound ? [NSString stringWithFormat:@"%ld. %@", (long)item.indexNumber, item.name] : item.name;
        _subtitleLabel.text = JFFormatDuration(item.runTimeTicks);
    } else {
        _titleLabel.text = item.name;
        _subtitleLabel.text = item.subtitle;
    }

    double percent = item.played ? 0 : item.playedPercentage;
    _progressTrack.hidden = percent <= 0;
    _progressFill.frame = CGRectMake(0, 0, _progressTrack.bounds.size.width * MIN(percent, 100) / 100, 6);

    CGFloat w = _frameView.bounds.size.width;
    _checkView.hidden = !item.played || item.isFolder;
    if (item.played) {
        _badge.hidden = YES;
    } else if (item.unplayedItemCount > 0 && ([item.type isEqualToString:@"Series"] || [item.type isEqualToString:@"Season"])) {
        _badgeLabel.text = [NSString stringWithFormat:@"%ld", (long)item.unplayedItemCount];
        CGFloat bw = MAX(36, [_badgeLabel sizeThatFits:CGSizeMake(200, 36)].width + 20);
        _badge.frame = CGRectMake(w - bw - 12, 12, bw, 36);
        _badgeLabel.frame = _badge.bounds;
        _badge.hidden = NO;
    } else {
        _badge.hidden = YES;
    }
}

- (void)setShowsSeriesTitle:(BOOL)showsSeriesTitle {
    _showsSeriesTitle = showsSeriesTitle;
    self.item = _item;
}

- (void)loadImage {
    if (_imageRequested || !_item) {
        return;
    }
    _imageRequested = YES;
    CGSize size = _frameView.bounds.size;
    UILabel *placeholder = _placeholder;
    [_imageView jf_setImageURL:[_item imageURLForShape:_shape width:size.width height:size.height]
                          size:size cornerRadius:kCornerRadius shown:^{ placeholder.hidden = YES; }];
}

- (void)setHighlighted:(BOOL)highlighted {
    [self setHighlighted:highlighted animated:NO];
}

- (void)setHighlighted:(BOOL)focused animated:(BOOL)animated {
    _highlighted = focused;
    void (^changes)(void) = ^{
        // Scale around the image's top centre so the text below moves with it.
        CGFloat s = focused ? kFocusScale : 1;
        self->_frameView.transform = CGAffineTransformMakeScale(s, s);
        CGFloat grow = self->_frameView.bounds.size.height * (s - 1) / 2;
        self->_titleLabel.transform = CGAffineTransformMakeTranslation(0, grow);
        self->_subtitleLabel.transform = CGAffineTransformMakeTranslation(0, grow);
    };
    _frameView.layer.borderWidth = focused ? 4 : 0;
    if (animated) {
        [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionBeginFromCurrentState
                         animations:changes completion:nil];
    } else {
        changes();
    }
    if (focused) {
        [self.superview bringSubviewToFront:self];
    }
}

@end
