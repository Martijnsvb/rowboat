#import "JFSettingsScreen.h"
#import "JFAPIClient.h"
#import "JFControls.h"
#import "JFListView.h"
#import "JFQuickConnectScreen.h"
#import "JFServerScreen.h"
#import "JFAboutScreen.h"
#import "JFSettings.h"
#import "JFTheme.h"
#import "JFLog.h"

/// Streaming quality choices, in bits per second.
static NSArray *JFQualityChoices(void) {
    return @[@4000000, @8000000, @12000000, @15000000, @20000000, @30000000];
}

static NSString *JFQualityName(NSInteger bitrate) {
    NSString *name = [NSString stringWithFormat:@"%ld Mbps", (long)(bitrate / 1000000)];
    return bitrate == 30000000 ? [name stringByAppendingString:@" (default)"] : name;
}

@implementation JFSettingsScreen {
    UILabel *_heading;
    UILabel *_hint;
    JFListView *_list;
    JFOptionPanel *_panel;
}

- (instancetype)init {
    if ((self = [super init])) {
        self.title = @"Settings";
    }
    return self;
}

- (void)viewDidLoad {
    self.view.backgroundColor = [JFTheme backgroundColor];
    _heading = [[UILabel alloc] init];
    _heading.font = [JFTheme fontOfSize:56 weight:JFFontWeightBold];
    _heading.textColor = [JFTheme primaryTextColor];
    _heading.backgroundColor = [UIColor clearColor];
    _heading.text = @"Settings";
    [self.view addSubview:_heading];
    _list = [[JFListView alloc] init];
    [self.view addSubview:_list];
    _hint = [[UILabel alloc] init];
    _hint.font = [JFTheme fontOfSize:26 weight:JFFontWeightRegular];
    _hint.textColor = [JFTheme secondaryTextColor];
    _hint.backgroundColor = [UIColor clearColor];
    _hint.text = @"Select: change   ·   Menu: back";
    [self.view addSubview:_hint];
}

- (void)viewDidLayoutSubviews {
    CGRect b = self.view.bounds;
    CGFloat x = 140, w = b.size.width - 2 * x;
    _heading.frame = CGRectMake(x, 110, w, 70);
    _list.frame = CGRectMake(x, 230, w, b.size.height - 230 - 150);
    _hint.frame = CGRectMake(x, b.size.height - 110, w, 36);
}

- (void)viewWillAppear {
    [self rebuildRows];  // the server or user may have changed on another screen
}

- (void)rebuildRows {
    JFSettings *settings = [JFSettings shared];
    __weak JFSettingsScreen *weakSelf = self;

    NSString *serverName = settings.serverName ?: (settings.serverURL ? [NSURL URLWithString:settings.serverURL].host : nil);
    JFListRow *server = [JFListRow rowWithTitle:@"Server" detail:settings.serverURL ?: @"No server chosen yet."
                                          value:serverName ?: @"Choose…"];
    server.action = ^{ [weakSelf chooseServer]; };

    JFListRow *account = [JFListRow rowWithTitle:@"Account"
                                          detail:settings.isSignedIn ? @"Sign out, or sign in as someone else."
                                                                     : @"Sign in with Quick Connect."
                                           value:settings.isSignedIn ? settings.userName : @"Not signed in"];
    account.action = ^{ [weakSelf account]; };

    JFListRow *quality = [JFListRow rowWithTitle:@"Streaming quality"
                                          detail:@"The most the server may send. Lower it if playback stutters over Wi-Fi."
                                           value:JFQualityName(settings.maxBitrate)];
    quality.action = ^{ [weakSelf chooseQuality]; };

    JFListRow *upNext = [JFListRow rowWithTitle:@"Up Next during the last minute"
                                         detail:@"On: the next episode's card shows in the last minute and the next episode "
                                                @"starts right after.\nOff: the card shows after the episode ends, with a "
                                                @"10-second countdown."
                                          value:settings.upNextInLastMinute ? @"On" : @"Off"];
    upNext.valueHighlighted = settings.upNextInLastMinute;
    upNext.action = ^{
        settings.upNextInLastMinute = !settings.upNextInLastMinute;
        JFLog(@"settings: up next in the last minute -> %@", settings.upNextInLastMinute ? @"on" : @"off");
        [weakSelf rebuildRows];
    };

    JFListRow *about = [JFListRow rowWithTitle:@"About" detail:@"Version, server and Apple TV details."
                                         value:nil];
    about.action = ^{ [weakSelf pushScreen:[[JFAboutScreen alloc] init]]; };

    NSInteger focus = _list.focus;
    _list.rows = @[server, account, quality, upNext, about];
    _list.focus = focus;
    [_list refresh];
}

// ---------------------------------------------------------------- actions

- (JFQuickConnectScreen *)signInScreen {
    JFQuickConnectScreen *signIn = [[JFQuickConnectScreen alloc] init];
    signIn.onSignedIn = ^(JFQuickConnectScreen *screen) { [screen popScreen]; };
    return signIn;
}

- (void)chooseServer {
    JFServerScreen *servers = [[JFServerScreen alloc] init];
    __weak JFSettingsScreen *weakSelf = self;
    servers.onChosen = ^(JFServerScreen *screen) {
        // A new server needs a new sign-in.
        if ([JFSettings shared].isSignedIn) {
            [screen popScreen];
        } else {
            [screen replaceWithScreen:[weakSelf signInScreen]];
        }
    };
    [self pushScreen:servers];
}

- (void)account {
    JFSettings *settings = [JFSettings shared];
    if (!settings.serverURL) {
        [self chooseServer];
        return;
    }
    if (!settings.isSignedIn) {
        [self pushScreen:[self signInScreen]];
        return;
    }
    _panel = [[JFOptionPanel alloc] initWithTitle:settings.userName ?: @"Account"];
    _panel.sections = @[@{@"title": @"Account", @"options": @[@"Sign in as someone else", @"Sign out"],
                          @"selected": @(-1)}];
    __weak JFSettingsScreen *weakSelf = self;
    _panel.onSelect = ^(NSInteger section, NSInteger option) {
        JFSettingsScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf->_panel dismiss];
        if (option == 0) {
            [strongSelf pushScreen:[strongSelf signInScreen]];
        } else {
            JFLog(@"settings: signing out");
            [[JFAPIClient shared] logout];
            [[JFSettings shared] signOut];
            [strongSelf rebuildRows];
        }
    };
    [_panel presentInView:self.view];
}

- (void)chooseQuality {
    NSArray *choices = JFQualityChoices();
    NSMutableArray *names = [NSMutableArray array];
    NSInteger selected = -1;
    for (NSUInteger i = 0; i < choices.count; i++) {
        NSInteger bitrate = [choices[i] integerValue];
        [names addObject:JFQualityName(bitrate)];
        if (bitrate == [JFSettings shared].maxBitrate) selected = i;
    }
    _panel = [[JFOptionPanel alloc] initWithTitle:@"Streaming quality"];
    _panel.sections = @[@{@"title": @"Maximum bitrate", @"options": names, @"selected": @(selected)}];
    __weak JFSettingsScreen *weakSelf = self;
    _panel.onSelect = ^(NSInteger section, NSInteger option) {
        JFSettingsScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        [JFSettings shared].maxBitrate = [choices[option] integerValue];
        JFLog(@"settings: streaming quality -> %@", names[option]);
        [strongSelf->_panel dismiss];
        [strongSelf rebuildRows];
    };
    [_panel presentInView:self.view];
}

// ---------------------------------------------------------------- remote

- (BOOL)handlesButton:(JFRemoteButton)button {
    return button != JFRemoteButtonMenu || _panel.presented;
}

- (BOOL)handleButton:(JFRemoteButton)button {
    if (_panel.presented) {
        return [_panel handleButton:button];
    }
    switch (button) {
        case JFRemoteButtonUp:
        case JFRemoteButtonDown:
            [_list moveFocus:button == JFRemoteButtonDown ? 1 : -1];
            return YES;
        case JFRemoteButtonSelect:
        case JFRemoteButtonPlayPause:
            if (_list.focusedRow.action) _list.focusedRow.action();
            return YES;
        case JFRemoteButtonMenu:
            return NO;
        default:
            return YES;
    }
}

@end
