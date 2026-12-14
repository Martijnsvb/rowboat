#import "JFItemScreen.h"
#import "JFGridScreen.h"
#import "JFPlayerScreen.h"
#import "JFShelfView.h"
#import "JFControls.h"
#import "JFImageLoader.h"
#import "JFAPIClient.h"
#import "JFTracks.h"
#import "JFTheme.h"
#import "JFLog.h"

static const CGFloat kInset = 110;
static const CGFloat kTop = 140;
static const CGFloat kButtonsY = 640;
static const CGFloat kShelfY = 790;

static NSString *JFClock(long long ticks) {
    long s = (long)(ticks / JFTicksPerSecond);
    return s >= 3600 ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", s / 3600, (s / 60) % 60, s % 60]
                     : [NSString stringWithFormat:@"%ld:%02ld", s / 60, s % 60];
}

@implementation JFItemScreen {
    JFItem *_item;
    JFItem *_nextUp;
    NSArray *_actions;  // blocks, parallel to the button titles
    BOOL _appearedOnce;
    BOOL _shelfActive;
    JFTrackSet *_tracks;      // of the item's first media source (detail results only)
    NSInteger _audioIndex;    // chosen stream, or JFTrackAuto for the server's default
    NSInteger _subtitleIndex;
    JFOptionPanel *_panel;

    JFBackdropView *_backdrop;
    UIView *_content;
    UIView *_artFrame;
    UIImageView *_art;
    UILabel *_kicker;
    UILabel *_titleLabel;
    UILabel *_detail;
    UILabel *_genres;
    UILabel *_tracksLabel;
    UILabel *_overview;
    JFButtonRow *_buttons;
    JFShelfView *_shelf;
}

- (instancetype)initWithItem:(JFItem *)item {
    if ((self = [super init])) {
        _item = item;
        _audioIndex = JFTrackAuto;
        _subtitleIndex = JFTrackAuto;
        self.title = item.name;
    }
    return self;
}

- (BOOL)isSeries {
    return [_item.type isEqualToString:@"Series"];
}

- (BOOL)isEpisode {
    return [_item.type isEqualToString:@"Episode"];
}

- (UILabel *)label:(CGFloat)size weight:(JFFontWeight)weight color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.font = [JFTheme fontOfSize:size weight:weight];
    label.textColor = color;
    label.backgroundColor = [UIColor clearColor];
    [_content addSubview:label];
    return label;
}

- (void)viewDidLoad {
    self.view.backgroundColor = nil;  // the backdrop view covers the screen
    _backdrop = [[JFBackdropView alloc] init];
    [self.view addSubview:_backdrop];
    _content = [[UIView alloc] init];
    [self.view addSubview:_content];

    _artFrame = [[UIView alloc] init];
    _artFrame.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
    _artFrame.layer.cornerRadius = 10;  // the image itself is pre-rounded: no clipping
    [_content addSubview:_artFrame];
    _art = [[UIImageView alloc] init];
    _art.contentMode = UIViewContentModeScaleToFill;
    [_artFrame addSubview:_art];

    _kicker = [self label:34 weight:JFFontWeightMedium color:[JFTheme secondaryTextColor]];
    _titleLabel = [self label:60 weight:JFFontWeightBold color:[JFTheme primaryTextColor]];
    _titleLabel.numberOfLines = 2;
    _detail = [self label:28 weight:JFFontWeightRegular color:[JFTheme secondaryTextColor]];
    _genres = [self label:26 weight:JFFontWeightRegular color:[JFTheme secondaryTextColor]];
    _tracksLabel = [self label:26 weight:JFFontWeightRegular color:[JFTheme secondaryTextColor]];
    _overview = [self label:30 weight:JFFontWeightRegular color:[UIColor colorWithWhite:0.88 alpha:1]];
    _overview.numberOfLines = 0;
    _overview.lineBreakMode = NSLineBreakByTruncatingTail;

    _buttons = [[JFButtonRow alloc] init];
    _buttons.active = YES;
    [_content addSubview:_buttons];

    if (self.isSeries || self.isEpisode) {
        _shelf = [[JFShelfView alloc] initWithTitle:self.isSeries ? @"Seasons" : @"Episodes"
                                              shape:self.isSeries ? JFImageShapePoster : JFImageShapeLandscape];
        _shelf.horizontalInset = kInset;
        _shelf.hidden = YES;
        [_content addSubview:_shelf];
    }
    [self render];
}

- (CGSize)artSize {
    return self.isEpisode ? CGSizeMake(560, 315) : CGSizeMake(340, 510);
}

- (void)viewDidLayoutSubviews {
    CGRect b = self.view.bounds;
    _backdrop.frame = b;
    CGRect content = _content.frame;
    content.size = b.size;
    _content.frame = content;
    [self layoutText];
}

- (void)layoutText {
    CGRect b = self.view.bounds;
    CGSize art = self.artSize;
    _artFrame.frame = CGRectMake(kInset, kTop, art.width, art.height);
    _art.frame = _artFrame.bounds;
    CGFloat x = kInset + art.width + 70, w = b.size.width - x - kInset;
    CGFloat y = kTop - 6;
    if (_kicker.text.length) {
        _kicker.frame = CGRectMake(x, y, w, 44);
        y += 50;
    }
    CGSize title = [_titleLabel sizeThatFits:CGSizeMake(w, 160)];
    _titleLabel.frame = CGRectMake(x, y, w, MIN(title.height, 150));
    y += _titleLabel.frame.size.height + 14;
    _detail.frame = CGRectMake(x, y, w, 36);
    y += 44;
    if (_genres.text.length) {
        _genres.frame = CGRectMake(x, y, w, 34);
        y += 42;
    }
    _tracksLabel.hidden = !_tracksLabel.text.length;
    if (_tracksLabel.text.length) {
        _tracksLabel.frame = CGRectMake(x, y, w, 34);
        y += 42;
    }
    y += 12;
    CGFloat maxHeight = kButtonsY - 30 - y;
    CGFloat lineHeight = _overview.font.lineHeight;
    _overview.numberOfLines = MAX(1, (NSInteger)floor(maxHeight / lineHeight));
    CGSize overview = [_overview sizeThatFits:CGSizeMake(w, maxHeight)];
    _overview.frame = CGRectMake(x, y, w, MIN(overview.height, maxHeight));
    // Episodes have a short still: put the buttons under it instead of beside it.
    CGFloat buttonsX = self.isEpisode ? kInset : x;
    // The row keeps 16 pt on each side for the focused button's zoom.
    _buttons.frame = CGRectMake(buttonsX - 16, kButtonsY, b.size.width - buttonsX - kInset + 32, [JFButtonRow height]);
    _shelf.frame = CGRectMake(0, kShelfY, b.size.width, [JFShelfView heightForShape:_shelf.shape]);
}

/// Fills every view from _item / _nextUp and rebuilds the buttons.
- (void)render {
    JFItem *item = _item;
    _kicker.text = self.isEpisode ? item.seriesName : nil;
    _titleLabel.text = item.name;
    _detail.text = item.detailLine;
    NSArray *genres = [item.raw[@"Genres"] isKindOfClass:[NSArray class]] ? item.raw[@"Genres"] : nil;
    _genres.text = genres.count ? [[genres subarrayWithRange:NSMakeRange(0, MIN(genres.count, 4))] componentsJoinedByString:@", "] : nil;
    _overview.text = item.overview;
    JFTrackSet *tracks = item.isPlayable ? [JFTrackSet trackSetWithItem:item.raw] : nil;
    if (tracks) {
        _tracks = tracks;
    }
    _tracksLabel.text = _tracks ? [NSString stringWithFormat:@"Audio: %@     Subtitles: %@",
                                   [_tracks audioTitleFor:_audioIndex], [_tracks subtitleTitleFor:_subtitleIndex]] : nil;
    CGSize art = self.artSize;
    [_art jf_setImageURL:[item imageURLForShape:self.isEpisode ? JFImageShapeLandscape : JFImageShapePoster
                                          width:art.width height:art.height]
                    size:art cornerRadius:10 shown:nil];
    [_backdrop showItem:item];

    NSMutableArray *titles = [NSMutableArray array];
    NSMutableArray *actions = [NSMutableArray array];
    __weak JFItemScreen *weakSelf = self;
    void (^add)(NSString *, void (^)(void)) = ^(NSString *title, void (^action)(void)) {
        [titles addObject:title];
        [actions addObject:[action copy]];
    };

    if (item.isPlayable) {
        if (item.playbackPositionTicks > 0 && !item.played) {
            add([NSString stringWithFormat:@"Resume from %@", JFClock(item.playbackPositionTicks)], ^{
                [weakSelf play:item from:-1];
            });
            add(@"Play from Beginning", ^{ [weakSelf play:item from:0]; });
        } else {
            add(@"Play", ^{ [weakSelf play:item from:0]; });
        }
    } else if (self.isSeries && _nextUp) {
        JFItem *next = _nextUp;
        NSString *code = next.episodeCode ?: next.name;
        if (next.playbackPositionTicks > 0) {
            add([NSString stringWithFormat:@"Resume %@", code], ^{ [weakSelf play:next from:-1]; });
        } else {
            add([NSString stringWithFormat:@"Play %@", code], ^{ [weakSelf play:next from:0]; });
        }
    }
    if (item.isPlayable && _tracks.hasChoices) {
        add(@"Audio & Subtitles", ^{ [weakSelf showTrackPanel]; });
    }
    add(item.played ? @"Mark Unwatched" : @"Mark Watched", ^{ [weakSelf togglePlayed]; });
    if (self.isEpisode && item.seriesId) {
        add(@"Go to Series", ^{ [weakSelf openSeries]; });
    }
    _actions = actions;
    _buttons.titles = titles;
    [self layoutText];
}

- (void)viewWillAppear {
    // Every time: after playback the position and watched state have changed.
    [self refresh];
    _appearedOnce = YES;
}

- (void)refresh {
    __weak JFItemScreen *weakSelf = self;
    NSString *itemId = _item.itemId;
    [[JFAPIClient shared] item:itemId completion:^(NSDictionary *json, NSError *error) {
        JFItemScreen *strongSelf = weakSelf;
        if (!strongSelf || ![json isKindOfClass:[NSDictionary class]]) return;
        strongSelf->_item = [[JFItem alloc] initWithDictionary:json];
        [strongSelf render];
    }];
    if (self.isSeries) {
        [[JFAPIClient shared] nextUpForSeries:itemId completion:^(id json, NSError *error) {
            JFItemScreen *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf->_nextUp = [JFItem itemsFromJSON:json].firstObject;
            [strongSelf render];
        }];
        [[JFAPIClient shared] seasonsOfSeries:itemId completion:^(id json, NSError *error) {
            [weakSelf showShelfItems:[JFItem itemsFromJSON:json]];
        }];
    } else if (self.isEpisode && _item.seriesId && _item.seasonId) {
        [[JFAPIClient shared] episodesOfSeries:_item.seriesId season:_item.seasonId completion:^(id json, NSError *error) {
            [weakSelf showShelfItems:[JFItem itemsFromJSON:json]];
        }];
    }
}

- (void)showShelfItems:(NSArray *)items {
    BOOL first = !_shelf.items;
    _shelf.items = items;
    _shelf.hidden = items.count == 0;
    if (first && self.isEpisode) {
        // Start the shelf on this episode.
        NSUInteger index = [[items valueForKey:@"itemId"] indexOfObject:_item.itemId];
        if (index != NSNotFound) {
            for (NSUInteger i = 0; i < index; i++) {
                [_shelf moveBy:1];
            }
        }
    }
}

// ------------------------------------------------------------------ actions

- (void)play:(JFItem *)item from:(double)seconds {
    // The chosen tracks belong to this screen's item, not to a series' next episode.
    BOOL own = [item.itemId isEqualToString:_item.itemId];
    [self pushScreen:[[JFPlayerScreen alloc] initWithItem:item.raw startSeconds:seconds
                                               audioIndex:own ? _audioIndex : JFTrackAuto
                                            subtitleIndex:own ? _subtitleIndex : JFTrackAuto]];
}

/// Opens the audio / subtitle panel; a choice shows at once in the tracks line.
- (void)showTrackPanel {
    JFTrackSet *tracks = _tracks;
    if (!tracks) return;
    _panel = [[JFOptionPanel alloc] initWithTitle:@"Audio & Subtitles"];
    _panel.sections = JFTrackSections(tracks, _audioIndex, _subtitleIndex);
    __weak JFItemScreen *weakSelf = self;
    _panel.onSelect = ^(NSInteger section, NSInteger option) {
        JFItemScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (section == 0) {
            strongSelf->_audioIndex = [tracks.audio[option] index];
        } else {
            strongSelf->_subtitleIndex = option == 0 ? JFTrackOff : [tracks.subtitles[option - 1] index];
        }
        [strongSelf render];
    };
    [_panel presentInView:self.view];
}

- (void)togglePlayed {
    BOOL played = !_item.played;
    __weak JFItemScreen *weakSelf = self;
    [[JFAPIClient shared] setPlayed:played item:_item.itemId completion:^(id json, NSError *error) {
        [weakSelf refresh];
    }];
}

- (void)openSeries {
    JFItem *series = [[JFItem alloc] initWithDictionary:@{@"Id": _item.seriesId, @"Name": _item.seriesName ?: @"",
                                                          @"Type": @"Series"}];
    [self pushScreen:[[JFItemScreen alloc] initWithItem:series]];
}

// ------------------------------------------------------------------ focus

- (void)setShelfActive:(BOOL)active {
    _shelfActive = active;
    _shelf.active = active;
    _buttons.active = !active;
    CGFloat shift = 0;
    if (active) {
        CGFloat bottom = kShelfY + [JFShelfView heightForShape:_shelf.shape];
        shift = MAX(0, bottom - self.view.bounds.size.height + 30);
    }
    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_content.frame;
        frame.origin.y = -shift;
        self->_content.frame = frame;
    }];
    [_backdrop showItem:active ? _shelf.focusedItem : _item];
}

- (BOOL)handlesButton:(JFRemoteButton)button {
    return button != JFRemoteButtonMenu;
}

- (BOOL)handleButton:(JFRemoteButton)button {
    if (_panel.presented) {
        return [_panel handleButton:button];
    }
    switch (button) {
        case JFRemoteButtonLeft:
        case JFRemoteButtonRight: {
            NSInteger delta = button == JFRemoteButtonLeft ? -1 : 1;
            if (_shelfActive) {
                if ([_shelf moveBy:delta]) [_backdrop showItem:_shelf.focusedItem];
            } else {
                [_buttons moveBy:delta];
            }
            return YES;
        }
        case JFRemoteButtonDown:
            if (!_shelfActive && _shelf && !_shelf.hidden) {
                [self setShelfActive:YES];
            }
            return YES;
        case JFRemoteButtonUp:
            if (_shelfActive) {
                [self setShelfActive:NO];
            }
            return YES;
        case JFRemoteButtonSelect:
        case JFRemoteButtonPlayPause:
            if (_shelfActive) {
                JFScreen *next = JFScreenForItem(_shelf.focusedItem);
                if (next) [self pushScreen:next];
            } else if (_buttons.focusedIndex < (NSInteger)_actions.count) {
                void (^action)(void) = _actions[_buttons.focusedIndex];
                action();
            }
            return YES;
        default:
            return NO;
    }
}

@end
