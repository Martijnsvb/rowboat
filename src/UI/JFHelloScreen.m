#import "JFHelloScreen.h"
#import "JFBackRow.h"
#import "JFTheme.h"
#import "JFLog.h"

// Note: +[UIFont systemFontOfSize:] resolves to .SanFranciscoDisplay on software
// 8.4.4, which has no glyphs installed. Always go through JFTheme.

@implementation JFHelloScreen {
    UILabel *_title;
    UILabel *_info;
    UILabel *_events;
    NSMutableArray *_lines;
}

- (instancetype)init {
    if ((self = [super init])) {
        self.title = @"Jellyfin";
        _lines = [NSMutableArray array];
    }
    return self;
}

- (UILabel *)labelWithFont:(UIFont *)font color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.font = font;
    label.textColor = color;
    label.backgroundColor = [UIColor clearColor];
    label.numberOfLines = 0;
    [self.view addSubview:label];
    return label;
}

- (void)viewDidLoad {
    self.view.backgroundColor = [JFTheme backgroundColor];
    _title = [self labelWithFont:[JFTheme fontOfSize:56 weight:JFFontWeightBold] color:[JFTheme primaryTextColor]];
    _title.text = @"Rowboat";
    _info = [self labelWithFont:[JFTheme fontOfSize:26 weight:JFFontWeightRegular] color:[JFTheme secondaryTextColor]];
    _events = [self labelWithFont:[JFTheme fontOfSize:30 weight:JFFontWeightRegular] color:[JFTheme primaryTextColor]];
    _events.text = @"Press buttons on the remote (Menu goes back).";
}

- (void)viewWillAppear {
    [self updateInfo];
    [self layout];
}

- (void)viewDidLayoutSubviews {
    [self updateInfo];
    [self layout];
}

- (void)layout {
    CGRect b = self.view.bounds;
    CGFloat x = b.size.width * 0.08, w = b.size.width * 0.84, y = b.size.height * 0.1;
    _title.frame = CGRectMake(x, y, w, 70);
    y += 80;
    _info.frame = CGRectMake(x, y, w, 36);
    y += 80;
    _events.frame = CGRectMake(x, y, w, MAX(0, b.size.height - y - 60));
    [_events sizeToFit];
}

- (void)updateInfo {
    UIScreen *screen = [UIScreen mainScreen];
    NSString *info = [NSString stringWithFormat:
        @"View %.0fx%.0f, screen %.0fx%.0f @%.1fx, iOS %@",
        self.view.bounds.size.width, self.view.bounds.size.height,
        screen.bounds.size.width, screen.bounds.size.height, screen.scale,
        [[UIDevice currentDevice] systemVersion]];
    if (![info isEqualToString:_info.text]) {
        _info.text = info;
        JFLogDebug(@"hello screen: %@", info);
    }
}

- (BOOL)handleEvent:(id)rawEvent {
    id<JFBREvent> event = rawEvent;
    static NSArray *names;
    if (!names) {
        names = @[@"?", @"Menu", @"Select / Play", @"Play/Pause", @"Up", @"Down", @"Left", @"Right"];
    }
    JFRemoteButton button = [JFScreen buttonForEvent:rawEvent];
    if ([event value] == 1) {
        NSString *line = [NSString stringWithFormat:@"%@   (action %d)", names[button], [event remoteAction]];
        [_lines insertObject:line atIndex:0];
        while (_lines.count > 8) {
            [_lines removeLastObject];
        }
        _events.text = [_lines componentsJoinedByString:@"\n"];
        [self layout];
    }
    return [super handleEvent:rawEvent];  // Menu goes back
}

@end
