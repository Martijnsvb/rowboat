#import "JFGridScreen.h"
#import "JFGridView.h"
#import "JFControls.h"
#import "JFItemScreen.h"
#import "JFQuickConnectScreen.h"
#import "JFAPIClient.h"
#import "JFSettings.h"
#import "JFServerScreen.h"
#import "JFTheme.h"
#import "JFLog.h"

static const NSInteger kPageSize = 60;

/// Sort choices for a library grid: {name, sortBy, sortOrder}.
static NSArray *JFSortChoices(void) {
    return @[@{@"name": @"Name", @"sortBy": @"SortName", @"sortOrder": @"Ascending"},
             @{@"name": @"Date added", @"sortBy": @"DateCreated,SortName", @"sortOrder": @"Descending"},
             @{@"name": @"Release date", @"sortBy": @"PremiereDate,ProductionYear,SortName", @"sortOrder": @"Descending"},
             @{@"name": @"Rating", @"sortBy": @"CommunityRating,SortName", @"sortOrder": @"Descending"},
             @{@"name": @"Random", @"sortBy": @"Random", @"sortOrder": @"Ascending"}];
}

/// Filter choices: {name, filters (Jellyfin ItemFilter, absent for all)}.
static NSArray *JFShowChoices(void) {
    return @[@{@"name": @"All"}, @{@"name": @"Unwatched", @"filters": @"IsUnplayed"},
             @{@"name": @"Watched", @"filters": @"IsPlayed"}, @{@"name": @"Favorites", @"filters": @"IsFavorite"}];
}

/// The "Name · All" button left of the grid's title row; Up from the top row focuses it.
@interface JFPillView : UIView
@property (nonatomic, copy) NSString *text;
@property (nonatomic, getter=isSelected) BOOL selected;
@end

@implementation JFPillView {
    UILabel *_label;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.layer.cornerRadius = 23;  // no masksToBounds: cheap
        _label = [[UILabel alloc] init];
        _label.font = [JFTheme fontOfSize:26 weight:JFFontWeightMedium];
        _label.backgroundColor = [UIColor clearColor];
        _label.textAlignment = NSTextAlignmentCenter;
        [self addSubview:_label];
        [self applyStyle];
    }
    return self;
}

- (void)setText:(NSString *)text {
    _text = [text copy];
    _label.text = text;
}

- (CGFloat)preferredWidth {
    return [_label sizeThatFits:CGSizeMake(1000, 46)].width + 48;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _label.frame = CGRectInset(self.bounds, 20, 0);
}

- (void)applyStyle {
    self.backgroundColor = _selected ? [UIColor whiteColor] : [UIColor colorWithWhite:1 alpha:0.14];
    _label.textColor = _selected ? [JFTheme backgroundColor] : [JFTheme primaryTextColor];
}

- (void)setSelected:(BOOL)selected {
    _selected = selected;
    [self applyStyle];
}

@end

JFScreen *JFScreenForItem(JFItem *item) {
    if (!item) {
        return nil;
    }
    if ([item.type isEqualToString:@"Season"]) {
        return [JFGridScreen screenForSeason:item];
    }
    if (item.isFolder) {
        return [JFGridScreen screenForFolder:item];
    }
    return [[JFItemScreen alloc] initWithItem:item];
}

JFScreen *JFSignedInScreen(JFScreen *(^make)(void)) {
    JFSettings *settings = [JFSettings shared];
    if (settings.isSignedIn) {
        return make();
    }
    JFScreen *(^signIn)(void) = ^JFScreen *{
        JFQuickConnectScreen *screen = [[JFQuickConnectScreen alloc] init];
        screen.onSignedIn = ^(JFQuickConnectScreen *done) {
            [done replaceWithScreen:make()];
        };
        return screen;
    };
    if (settings.serverURL) {
        return signIn();
    }
    // First run: choose the server, then sign in, then go where the user was going.
    JFServerScreen *server = [[JFServerScreen alloc] init];
    server.onChosen = ^(JFServerScreen *screen) {
        [screen replaceWithScreen:[JFSettings shared].isSignedIn ? make() : signIn()];
    };
    return server;
}

static JFImageShape JFShapeForCollection(NSString *collectionType) {
    static NSSet *landscape;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ landscape = [NSSet setWithArray:@[@"homevideos", @"musicvideos", @"photos"]]; });
    return [landscape containsObject:collectionType] ? JFImageShapeLandscape : JFImageShapePoster;
}

@implementation JFGridScreen {
    JFPageLoader _loader;
    JFImageShape _shape;
    NSMutableDictionary *_items;     // @(index) -> JFItem
    NSMutableSet *_loadingPages;
    BOOL _loadedOnce;
    BOOL _appearedOnce;
    JFBackdropView *_backdrop;
    UILabel *_titleLabel;
    UILabel *_focusName;
    UILabel *_focusDetail;
    JFGridView *_grid;
    JFStatusView *_status;
    // Sort and filter (libraries of films, series, collections...)
    NSString *_libraryId;
    NSString *_types;
    BOOL _browsable;
    NSDictionary *_fixedQuery;
    NSInteger _sortIndex;
    NSInteger _showIndex;
    NSString *_genre;
    NSArray *_genres;          // names, once loaded
    JFPillView *_pill;
    BOOL _pillFocused;
    JFOptionPanel *_panel;
    NSInteger _generation;     // bumped on every re-sort: late pages of an old order are dropped
}

+ (instancetype)screenForFolder:(JFItem *)folder {
    JFGridScreen *screen = [self screenForLibraryId:folder.itemId name:folder.name collectionType:folder.collectionType];
    if ([folder.type isEqualToString:@"BoxSet"]) {
        // A collection reads best in release order.
        screen->_fixedQuery = @{@"sortBy": @"ProductionYear,PremiereDate,SortName", @"sortOrder": @"Ascending"};
    }
    return screen;
}

/// What a library lists, like Jellyfin's own views: every film of a film library
/// (in any subfolder), every series of a TV library. Other libraries and plain
/// folders show their direct children.
static NSString *JFItemTypesForCollection(NSString *collectionType) {
    static NSDictionary *types;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        types = @{@"movies": @"Movie", @"tvshows": @"Series", @"boxsets": @"BoxSet", @"musicvideos": @"MusicVideo"};
    });
    return collectionType ? types[collectionType] : nil;
}

+ (instancetype)screenForLibraryId:(NSString *)libraryId name:(NSString *)name collectionType:(NSString *)collectionType {
    NSString *types = JFItemTypesForCollection(collectionType);
    JFGridScreen *screen = [[self alloc] initWithTitle:name shape:JFShapeForCollection(collectionType) loader:nil];
    screen->_libraryId = libraryId;
    screen->_types = types;
    screen->_browsable = types != nil;
    if (screen->_browsable) {
        NSDictionary *saved = [[JFSettings shared] browseOptionsForLibrary:libraryId];
        NSInteger sort = [saved[@"sort"] integerValue], show = [saved[@"show"] integerValue];
        screen->_sortIndex = sort >= 0 && sort < (NSInteger)JFSortChoices().count ? sort : 0;
        screen->_showIndex = show >= 0 && show < (NSInteger)JFShowChoices().count ? show : 0;
        screen->_genre = [saved[@"genre"] isKindOfClass:[NSString class]] ? saved[@"genre"] : nil;
    }
    __weak JFGridScreen *weakScreen = screen;
    screen->_loader = [^(NSInteger start, NSInteger limit, JFPageCompletion completion) {
        [[JFAPIClient shared] childrenOf:libraryId types:types extra:[weakScreen query] startIndex:start limit:limit
                              completion:^(NSDictionary *json, NSError *error) {
            NSInteger total = [json isKindOfClass:[NSDictionary class]] ? [json[@"TotalRecordCount"] integerValue] : 0;
            completion([JFItem itemsFromJSON:json], total, error);
        }];
    } copy];
    return screen;
}

+ (instancetype)screenForSeason:(JFItem *)season {
    NSString *seriesId = season.seriesId ?: season.raw[@"ParentId"];
    NSString *seasonId = season.itemId;
    JFPageLoader loader = ^(NSInteger start, NSInteger limit, JFPageCompletion completion) {
        // Seasons are short: one request returns every episode.
        [[JFAPIClient shared] episodesOfSeries:seriesId season:seasonId completion:^(id json, NSError *error) {
            NSArray *items = [JFItem itemsFromJSON:json];
            completion(start == 0 ? items : @[], items.count, error);
        }];
    };
    NSString *title = season.seriesName ? [NSString stringWithFormat:@"%@ · %@", season.seriesName, season.name] : season.name;
    return [[self alloc] initWithTitle:title shape:JFImageShapeLandscape loader:loader];
}

- (instancetype)initWithTitle:(NSString *)title shape:(JFImageShape)shape loader:(JFPageLoader)loader {
    if ((self = [super init])) {
        self.title = title;
        _shape = shape;
        _loader = [loader copy];
        _items = [NSMutableDictionary dictionary];
        _loadingPages = [NSMutableSet set];
    }
    return self;
}

- (UILabel *)label:(CGFloat)size weight:(JFFontWeight)weight color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.font = [JFTheme fontOfSize:size weight:weight];
    label.textColor = color;
    label.backgroundColor = [UIColor clearColor];
    [self.view addSubview:label];
    return label;
}

- (void)viewDidLoad {
    self.view.backgroundColor = nil;  // the backdrop view covers the screen
    _backdrop = [[JFBackdropView alloc] init];
    [self.view addSubview:_backdrop];
    _titleLabel = [self label:48 weight:JFFontWeightBold color:[JFTheme primaryTextColor]];
    _titleLabel.text = self.title;
    _focusName = [self label:32 weight:JFFontWeightMedium color:[JFTheme primaryTextColor]];
    _focusName.textAlignment = NSTextAlignmentRight;
    _focusDetail = [self label:24 weight:JFFontWeightRegular color:[JFTheme secondaryTextColor]];
    _focusDetail.textAlignment = NSTextAlignmentRight;

    _grid = [[JFGridView alloc] initWithShape:_shape];
    _grid.showsSeriesTitle = _showsSeriesTitle;
    __weak JFGridScreen *weakSelf = self;
    _grid.itemAtIndex = ^JFItem *(NSInteger index) {
        JFGridScreen *strongSelf = weakSelf;
        return strongSelf ? strongSelf->_items[@(index)] : nil;
    };
    _grid.needsIndex = ^(NSInteger index) {
        [weakSelf loadPage:index / kPageSize];
    };
    [self.view addSubview:_grid];
    _status = [[JFStatusView alloc] init];
    [self.view addSubview:_status];
    if (_browsable) {
        _pill = [[JFPillView alloc] init];
        [self.view addSubview:_pill];
        [self updatePill];
    }
}

- (void)viewDidLayoutSubviews {
    CGRect b = self.view.bounds;
    _backdrop.frame = b;
    _status.frame = b;
    CGFloat inset = 90;
    _titleLabel.frame = CGRectMake(inset, 48, b.size.width * 0.5, 60);
    _focusName.frame = CGRectMake(b.size.width * 0.45, 44, b.size.width * 0.55 - inset, 40);
    _focusDetail.frame = CGRectMake(b.size.width * 0.45, 86, b.size.width * 0.55 - inset, 32);
    _grid.frame = CGRectMake(0, 136, b.size.width, b.size.height - 136);
    [self layoutPill];
}

- (void)layoutPill {
    if (!_pill) return;
    CGRect b = self.view.bounds;
    CGFloat titleWidth = MIN([_titleLabel sizeThatFits:CGSizeMake(2000, 60)].width, b.size.width * 0.3);
    _titleLabel.frame = CGRectMake(90, 48, titleWidth, 60);
    _pill.frame = CGRectMake(90 + titleWidth + 30, 56, MIN([_pill preferredWidth], b.size.width * 0.32), 46);
}

- (void)viewWillAppear {
    if (!_appearedOnce) {
        _appearedOnce = YES;
        [_status showLoading:@"Loading…"];
        [self loadPage:0];
        if (_browsable) [self loadGenres];
    } else if (_loadedOnce) {
        // Back from the detail screen or the player: refresh watched state.
        [self reloadPage:_grid.focusedIndex / kPageSize];
    }
}

- (void)loadPage:(NSInteger)page {
    if (!_items[@(page * kPageSize)]) {
        [self reloadPage:page];  // ignores pages already in flight
    }
}

- (void)reloadPage:(NSInteger)page {
    if ([_loadingPages containsObject:@(page)]) {
        return;
    }
    [_loadingPages addObject:@(page)];
    __weak JFGridScreen *weakSelf = self;
    NSInteger generation = _generation;
    _loader(page * kPageSize, kPageSize, ^(NSArray *items, NSInteger total, NSError *error) {
        JFGridScreen *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_generation != generation) return;
        [strongSelf->_loadingPages removeObject:@(page)];
        [strongSelf page:page loaded:items total:total error:error];
    });
}

- (void)page:(NSInteger)page loaded:(NSArray *)items total:(NSInteger)total error:(NSError *)error {
    if (error && !_loadedOnce) {
        __weak JFGridScreen *weakSelf = self;
        [_status showError:[JFAPIClient messageForError:error] retry:^{ [weakSelf reloadAll]; }];
        return;
    }
    for (NSUInteger i = 0; i < items.count; i++) {
        _items[@(page * kPageSize + i)] = items[i];
    }
    BOOL first = !_loadedOnce;
    _loadedOnce = YES;
    if (total != _grid.count || first) {
        _grid.count = total;
    }
    if (total == 0) {
        [_status showMessage:self.isFiltered ? @"Nothing matches these filters."
                                             : @"Nothing here yet."];
        return;
    }
    [_status hide];
    if (first) {
        _grid.active = !_pillFocused;
    }
    [_grid reloadVisible];
    [self focusChanged];
}

// ------------------------------------------------------------------ sort and filter

- (BOOL)isFiltered {
    return _showIndex != 0 || _genre != nil;
}

/// Extra query parameters for the current sort and filters (nil: the defaults).
- (NSDictionary *)query {
    NSMutableDictionary *query = [NSMutableDictionary dictionary];
    if (_fixedQuery) [query addEntriesFromDictionary:_fixedQuery];
    if (_browsable) {
        NSDictionary *sort = JFSortChoices()[_sortIndex];
        query[@"sortBy"] = sort[@"sortBy"];
        query[@"sortOrder"] = sort[@"sortOrder"];
        NSString *filters = JFShowChoices()[_showIndex][@"filters"];
        if (filters) query[@"filters"] = filters;
        if (_genre) query[@"genres"] = _genre;
    }
    return query.count ? query : nil;
}

- (void)updatePill {
    NSMutableArray *parts = [NSMutableArray arrayWithObjects:JFSortChoices()[_sortIndex][@"name"],
                                                            JFShowChoices()[_showIndex][@"name"], nil];
    if (_genre) [parts addObject:_genre];
    _pill.text = [parts componentsJoinedByString:@" · "];
    [self layoutPill];
}

- (void)loadGenres {
    __weak JFGridScreen *weakSelf = self;
    [[JFAPIClient shared] genresIn:_libraryId types:_types completion:^(id json, NSError *error) {
        JFGridScreen *strongSelf = weakSelf;
        if (!strongSelf || error) return;
        NSMutableArray *names = [NSMutableArray array];
        for (JFItem *genre in [JFItem itemsFromJSON:json]) {
            if (genre.name.length) [names addObject:genre.name];
        }
        strongSelf->_genres = names;
    }];
}

/// Starts over from the first page (new sort or filter, or a retry).
- (void)reloadAll {
    _generation++;
    [_items removeAllObjects];
    [_loadingPages removeAllObjects];
    _loadedOnce = NO;
    _grid.focusedIndex = 0;
    _grid.count = 0;
    _grid.active = NO;
    _focusName.text = @"";
    _focusDetail.text = @"";
    [_status showLoading:@"Loading…"];
    [self loadPage:0];
    if (_browsable && !_genres) [self loadGenres];
}

- (void)setPillFocused:(BOOL)focused {
    _pillFocused = focused;
    _pill.selected = focused;
    _grid.active = !focused && _loadedOnce && _grid.count > 0;
    if (focused) {
        _focusName.text = @"Sort and filter";
        _focusDetail.text = @"Select to change";
    } else {
        [self focusChanged];
    }
}

- (void)showOptions {
    NSMutableArray *genreNames = [NSMutableArray arrayWithObject:@"All genres"];
    [genreNames addObjectsFromArray:_genres ?: @[]];
    NSInteger genreIndex = _genre ? (NSInteger)[genreNames indexOfObject:_genre] : 0;
    if (genreIndex == NSNotFound) {   // a saved genre the library no longer has
        [genreNames addObject:_genre];
        genreIndex = genreNames.count - 1;
    }
    _panel = [[JFOptionPanel alloc] initWithTitle:@"Sort and filter"];
    _panel.sections = @[
        @{@"title": @"Sort by", @"options": [JFSortChoices() valueForKey:@"name"], @"selected": @(_sortIndex)},
        @{@"title": @"Show", @"options": [JFShowChoices() valueForKey:@"name"], @"selected": @(_showIndex)},
        @{@"title": @"Genre", @"options": genreNames, @"selected": @(genreIndex)},
    ];
    __weak JFGridScreen *weakSelf = self;
    _panel.onSelect = ^(NSInteger section, NSInteger option) {
        JFGridScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (section == 0) strongSelf->_sortIndex = option;
        if (section == 1) strongSelf->_showIndex = option;
        if (section == 2) strongSelf->_genre = option == 0 ? nil : genreNames[option];
        [strongSelf optionsChanged];
    };
    _panel.onClose = ^{
        JFGridScreen *strongSelf = weakSelf;
        if (strongSelf) strongSelf->_panel = nil;
    };
    [_panel presentInView:self.view];
}

- (void)optionsChanged {
    NSMutableDictionary *saved = [@{@"sort": @(_sortIndex), @"show": @(_showIndex)} mutableCopy];
    if (_genre) saved[@"genre"] = _genre;
    [[JFSettings shared] setBrowseOptions:saved forLibrary:_libraryId];
    JFLogDebug(@"grid: sort %@, show %@%@", JFSortChoices()[_sortIndex][@"name"], JFShowChoices()[_showIndex][@"name"],
          _genre ? @", one genre" : @"");
    [self updatePill];
    [self reloadAll];
    _grid.active = NO;  // the focus stays on the button
}

- (void)focusChanged {
    JFItem *item = _items[@(_grid.focusedIndex)];
    if (_pillFocused) return;  // the labels describe the button
    _focusName.text = item ? (item.seriesName && _showsSeriesTitle ? item.seriesName : item.name) : @"";
    NSString *position = [NSString stringWithFormat:@"%ld of %ld", (long)_grid.focusedIndex + 1, (long)_grid.count];
    NSString *detail = item.detailLine;
    _focusDetail.text = detail.length ? [NSString stringWithFormat:@"%@    %@", detail, position] : position;
    [_backdrop showItem:item];
}

- (BOOL)handlesButton:(JFRemoteButton)button {
    return button != JFRemoteButtonMenu || _panel.presented;
}

- (BOOL)handleButton:(JFRemoteButton)button {
    if (_panel.presented) {
        return [_panel handleButton:button];
    }
    if (_pillFocused) {
        switch (button) {
            case JFRemoteButtonSelect:
            case JFRemoteButtonPlayPause:
                [self showOptions];
                return YES;
            case JFRemoteButtonDown:
                if (_loadedOnce && _grid.count > 0) [self setPillFocused:NO];
                return YES;
            case JFRemoteButtonMenu:
                return NO;
            default:
                return YES;
        }
    }
    if ([_status handleButton:button]) {
        return YES;
    }
    BOOL moved = NO;
    switch (button) {
        case JFRemoteButtonUp:
            moved = [_grid moveRows:-1];
            if (!moved && _pill) {
                [self setPillFocused:YES];
                return YES;
            }
            break;
        case JFRemoteButtonDown: moved = [_grid moveRows:1]; break;
        case JFRemoteButtonLeft: moved = [_grid moveColumns:-1]; break;
        case JFRemoteButtonRight: moved = [_grid moveColumns:1]; break;
        case JFRemoteButtonSelect:
        case JFRemoteButtonPlayPause: {
            JFScreen *next = JFScreenForItem(_items[@(_grid.focusedIndex)]);
            if (next) {
                [self pushScreen:next];
            }
            return YES;
        }
        default:
            return NO;
    }
    if (moved) {
        [self focusChanged];
    }
    return YES;
}

@end
