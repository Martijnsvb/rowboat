#import "JFHomeScreen.h"
#import "JFGridScreen.h"
#import "JFShelfView.h"
#import "JFGearButton.h"
#import "JFSettingsScreen.h"
#import "JFControls.h"
#import "JFAPIClient.h"
#import "JFSettings.h"
#import "JFItem.h"
#import "JFTheme.h"
#import "JFLog.h"

static const CGFloat kHeaderHeight = 120;
static const NSInteger kShelfLimit = 16;

/// Library types this client can browse and play.
static BOOL JFSupportedLibrary(JFItem *library) {
    static NSSet *unsupported;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        unsupported = [NSSet setWithArray:@[@"music", @"livetv", @"books", @"photos", @"playlists", @"folders"]];
    });
    return ![unsupported containsObject:library.collectionType ?: @""];
}

@implementation JFHomeScreen {
    JFBackdropView *_backdrop;
    UILabel *_header;
    UILabel *_userLabel;
    JFGearButton *_gear;
    BOOL _gearFocused;
    NSString *_loadedFor;             // "server|user" the shelves were loaded for
    UIView *_content;
    JFStatusView *_status;
    JFShelfView *_resume;
    JFShelfView *_nextUp;
    JFShelfView *_libraries;
    NSMutableArray *_latest;          // JFShelfView per library
    NSMutableArray *_shelves;         // all, in display order
    JFShelfView *_active;
    BOOL _appearedOnce;
    BOOL _userMoved;   // until the first key press, focus follows the topmost shelf as rows arrive
    NSInteger _pending;
}

- (instancetype)init {
    if ((self = [super init])) {
        self.title = @"Home";
        _latest = [NSMutableArray array];
        _shelves = [NSMutableArray array];
    }
    return self;
}

- (void)viewDidLoad {
    self.view.backgroundColor = nil;  // the backdrop view covers the screen
    _backdrop = [[JFBackdropView alloc] init];
    [self.view addSubview:_backdrop];

    _content = [[UIView alloc] init];
    [self.view addSubview:_content];

    _header = [[UILabel alloc] init];
    _header.font = [JFTheme fontOfSize:48 weight:JFFontWeightBold];
    _header.textColor = [JFTheme primaryTextColor];
    _header.backgroundColor = [UIColor clearColor];
    _header.text = @"Home";
    [_content addSubview:_header];
    _userLabel = [[UILabel alloc] init];
    _userLabel.font = [JFTheme fontOfSize:28 weight:JFFontWeightRegular];
    _userLabel.textColor = [JFTheme secondaryTextColor];
    _userLabel.textAlignment = NSTextAlignmentRight;
    _userLabel.backgroundColor = [UIColor clearColor];
    [_content addSubview:_userLabel];

    _gear = [[JFGearButton alloc] initWithFrame:CGRectMake(0, 0, 76, 76)];
    [_content addSubview:_gear];

    _libraries = [self addShelf:@"Libraries" shape:JFImageShapeLandscape];
    _resume = [self addShelf:@"Continue Watching" shape:JFImageShapeLandscape];
    _resume.showsSeriesTitle = YES;
    _nextUp = [self addShelf:@"Next Up" shape:JFImageShapeLandscape];
    _nextUp.showsSeriesTitle = YES;

    _status = [[JFStatusView alloc] init];
    [self.view addSubview:_status];
}

- (JFShelfView *)addShelf:(NSString *)title shape:(JFImageShape)shape {
    JFShelfView *shelf = [[JFShelfView alloc] initWithTitle:title shape:shape];
    shelf.hidden = YES;
    [_content addSubview:shelf];
    [_shelves addObject:shelf];
    return shelf;
}

- (NSArray *)visibleShelves {
    return [_shelves filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"hidden == NO"]];
}

- (void)viewDidLayoutSubviews {
    CGRect b = self.view.bounds;
    _backdrop.frame = b;
    _status.frame = b;
    [self layoutShelvesAnimated:NO];
}

- (void)layoutShelvesAnimated:(BOOL)animated {
    CGRect b = self.view.bounds;
    _header.frame = CGRectMake(90, 44, b.size.width / 2, 60);
    CGFloat gearX = b.size.width - 90 - 76;
    _gear.transform = CGAffineTransformIdentity;
    _gear.frame = CGRectMake(gearX, 36, 76, 76);
    [_gear setSelected:_gearFocused];
    _userLabel.frame = CGRectMake(b.size.width / 2, 54, gearX - 28 - b.size.width / 2, 40);
    CGFloat y = kHeaderHeight;
    CGFloat activeY = 0;
    for (JFShelfView *shelf in self.visibleShelves) {
        CGFloat h = [JFShelfView heightForShape:shelf.shape];
        shelf.frame = CGRectMake(0, y, b.size.width, h);
        if (shelf == _active) {
            activeY = y;
        }
        y += h;
    }
    // The active shelf sits just under the top edge (the first one under the header).
    // The first shelf stays under the header; later ones scroll up to just under the top edge.
    BOOL first = _active == self.visibleShelves.firstObject;
    CGFloat shift = _active && !first && !_gearFocused ? MAX(0, activeY - 60) : 0;
    shift = MIN(shift, MAX(0, y - b.size.height + 20));
    CGRect frame = CGRectMake(0, -shift, b.size.width, MAX(y, b.size.height));
    if (animated) {
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{ self->_content.frame = frame; } completion:nil];
    } else {
        _content.frame = frame;
    }
}

- (void)viewWillAppear {
    JFSettings *settings = [JFSettings shared];
    if (!settings.isSignedIn) {
        // Signed out in Settings: sign in again, then come back to a fresh Home.
        dispatch_async(dispatch_get_main_queue(), ^{
            [self replaceWithScreen:JFSignedInScreen(^JFScreen *{ return [[JFHomeScreen alloc] init]; })];
        });
        return;
    }
    _userLabel.text = settings.userName;
    NSString *account = [NSString stringWithFormat:@"%@|%@", settings.serverURL, settings.userId];
    if (_appearedOnce && ![account isEqualToString:_loadedFor]) {
        JFLog(@"home: the server or user changed; reloading");
        [self resetShelves];
        _appearedOnce = NO;
    }
    _loadedFor = account;
    if (!_appearedOnce) {
        _appearedOnce = YES;
        [_status showLoading:@"Loading your library…"];
        [self loadLibraries];
    }
    // Every time: playback elsewhere changes these two.
    [self loadResume];
    [self loadNextUp];
}

// ------------------------------------------------------------------ loading

/// Empties every shelf and drops the per-library ones (another user or server).
- (void)resetShelves {
    for (JFShelfView *shelf in _latest) {
        [shelf removeFromSuperview];
        [_shelves removeObject:shelf];
    }
    [_latest removeAllObjects];
    for (JFShelfView *shelf in _shelves) {
        shelf.items = @[];
        shelf.hidden = YES;
        shelf.active = NO;
    }
    _active = nil;
    _userMoved = NO;
    [self setGearFocused:NO];
    [_backdrop showItem:nil];
}

- (void)loadLibraries {
    __weak JFHomeScreen *weakSelf = self;
    _pending++;
    [[JFAPIClient shared] userViews:^(id json, NSError *error) {
        JFHomeScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_pending--;
        if (error) {
            [strongSelf->_status showError:[JFAPIClient messageForError:error] retry:^{
                JFHomeScreen *again = weakSelf;
                if (!again) return;
                [again resetShelves];
                [again->_status showLoading:@"Loading your library…"];
                [again loadLibraries];
                [again loadResume];
                [again loadNextUp];
            }];
            return;
        }
        NSMutableArray *libraries = [NSMutableArray array];
        NSMutableArray *cache = [NSMutableArray array];
        for (JFItem *library in [JFItem itemsFromJSON:json]) {
            if (!JFSupportedLibrary(library)) continue;
            [libraries addObject:library];
            [cache addObject:@{@"Id": library.itemId, @"Name": library.name,
                               @"CollectionType": library.collectionType ?: @""}];
        }
        [JFSettings shared].libraries = cache;
        [strongSelf showItems:libraries inShelf:strongSelf->_libraries];
        for (JFItem *library in libraries) {
            [strongSelf addLatestShelfForLibrary:library];
        }
    }];
}

- (void)addLatestShelfForLibrary:(JFItem *)library {
    BOOL landscape = [@[@"homevideos", @"musicvideos"] containsObject:library.collectionType ?: @""];
    JFShelfView *shelf = [self addShelf:[NSString stringWithFormat:@"Newly Added in %@", library.name]
                                  shape:landscape ? JFImageShapeLandscape : JFImageShapePoster];
    shelf.showsSeriesTitle = YES;
    [_latest addObject:shelf];
    __weak JFHomeScreen *weakSelf = self;
    _pending++;
    [[JFAPIClient shared] latestInLibrary:library.itemId limit:kShelfLimit completion:^(id json, NSError *error) {
        JFHomeScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_pending--;
        [strongSelf showItems:[JFItem itemsFromJSON:json] inShelf:shelf];
    }];
}

- (void)loadResume {
    __weak JFHomeScreen *weakSelf = self;
    _pending++;
    [[JFAPIClient shared] resumeItemsWithLimit:kShelfLimit completion:^(id json, NSError *error) {
        JFHomeScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_pending--;
        if (!error) [strongSelf showItems:[JFItem itemsFromJSON:json] inShelf:strongSelf->_resume];
    }];
}

- (void)loadNextUp {
    __weak JFHomeScreen *weakSelf = self;
    _pending++;
    [[JFAPIClient shared] nextUpWithLimit:kShelfLimit completion:^(id json, NSError *error) {
        JFHomeScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_pending--;
        if (!error) [strongSelf showItems:[JFItem itemsFromJSON:json] inShelf:strongSelf->_nextUp];
    }];
}

- (void)showItems:(NSArray *)items inShelf:(JFShelfView *)shelf {
    shelf.items = items;
    shelf.hidden = items.count == 0;
    if (shelf == _active && shelf.hidden) {
        _active.active = NO;
        _active = nil;
    }
    if (!_gearFocused && (!_active || (!_userMoved && _active != self.visibleShelves.firstObject))) {
        // Focus the first shelf with content once something has loaded.
        _active.active = NO;
        _active = self.visibleShelves.firstObject;
        _active.active = YES;
        if (_active) [self focusChanged];
    }
    if (self.visibleShelves.count) {
        [_status hide];
    } else if (_pending == 0) {
        [_status showMessage:@"Your libraries are empty."];
    }
    [self layoutShelvesAnimated:NO];
}

- (void)focusChanged {
    [_backdrop showItem:_active.focusedItem];
}

// ------------------------------------------------------------------ remote

- (BOOL)handlesButton:(JFRemoteButton)button {
    return button != JFRemoteButtonMenu;
}

- (void)setGearFocused:(BOOL)focused {
    if (_gearFocused == focused) return;
    _gearFocused = focused;
    [_gear setSelected:focused animated:YES];
    _active.active = !focused;
    [self layoutShelvesAnimated:YES];
}

- (BOOL)handleButton:(JFRemoteButton)button {
    if ([_status handleButton:button]) {
        return YES;
    }
    _userMoved = YES;
    if (_gearFocused) {
        switch (button) {
            case JFRemoteButtonSelect:
            case JFRemoteButtonPlayPause:
                [self pushScreen:[[JFSettingsScreen alloc] init]];
                return YES;
            case JFRemoteButtonDown:
                if (!_active) _active = self.visibleShelves.firstObject;
                if (_active) {
                    [self setGearFocused:NO];
                    [self focusChanged];
                }
                return YES;
            case JFRemoteButtonMenu:
                return NO;
            default:
                return YES;
        }
    }
    if (!_active) {
        if (button == JFRemoteButtonUp) [self setGearFocused:YES];
        return button != JFRemoteButtonMenu;
    }
    switch (button) {
        case JFRemoteButtonLeft:
        case JFRemoteButtonRight:
            if ([_active moveBy:button == JFRemoteButtonLeft ? -1 : 1]) {
                [self focusChanged];
            }
            return YES;
        case JFRemoteButtonUp:
        case JFRemoteButtonDown: {
            NSArray *visible = self.visibleShelves;
            NSInteger index = [visible indexOfObject:_active] + (button == JFRemoteButtonUp ? -1 : 1);
            if (index < 0) {
                [self setGearFocused:YES];
            } else if (index < (NSInteger)visible.count) {
                _active.active = NO;
                _active = visible[index];
                _active.active = YES;
                [self layoutShelvesAnimated:YES];
                [self focusChanged];
            }
            return YES;
        }
        case JFRemoteButtonSelect:
        case JFRemoteButtonPlayPause: {
            JFScreen *next = JFScreenForItem(_active.focusedItem);
            if (next) [self pushScreen:next];
            return YES;
        }
        default:
            return NO;
    }
}

@end
