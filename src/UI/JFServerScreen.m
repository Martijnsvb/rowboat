#import "JFServerScreen.h"
#import "JFBackRow.h"
#import "JFAPIClient.h"
#import "JFServerDiscovery.h"
#import "JFTextEntry.h"
#import "JFListView.h"
#import "JFSettings.h"
#import "JFTheme.h"
#import "JFLog.h"

static const NSTimeInterval kDiscoveryTimeout = 2.5;

/// Saves the server. A different one than before ends the session, which
/// belongs to the old server.
static void JFUseServer(NSString *url, NSDictionary *info) {
    JFSettings *settings = [JFSettings shared];
    NSString *serverId = [info[@"Id"] isKindOfClass:[NSString class]] ? info[@"Id"] : nil;
    BOOL same = (serverId && [settings.serverId isEqualToString:serverId]) ||
                (!settings.serverId && [settings.serverURL isEqualToString:url]);
    if (!same && settings.isSignedIn) {
        JFLogDebug(@"server: changed to %@, signing out of %@", url, settings.serverURL);
        [[JFAPIClient shared] logout];  // built now, so it still goes to the old server
        [settings signOut];
    }
    settings.serverURL = url;
    settings.serverId = serverId;
    NSString *name = [info[@"ServerName"] isKindOfClass:[NSString class]] ? info[@"ServerName"] : nil;
    settings.serverName = name;
    JFLogDebug(@"server: using %@ (%@)", name ?: @"?", url);
}

@implementation JFServerScreen {
    UILabel *_heading;
    UILabel *_status;
    JFListView *_list;
    NSArray *_servers;
    BOOL _searching;
    BOOL _connecting;
    BOOL _searched;
}

- (instancetype)init {
    if ((self = [super init])) {
        self.title = @"Server";
    }
    return self;
}

- (void)viewDidLoad {
    self.view.backgroundColor = [JFTheme backgroundColor];
    _heading = [[UILabel alloc] init];
    _heading.font = [JFTheme fontOfSize:56 weight:JFFontWeightBold];
    _heading.textColor = [JFTheme primaryTextColor];
    _heading.backgroundColor = [UIColor clearColor];
    _heading.text = @"Jellyfin Server";
    [self.view addSubview:_heading];
    _status = [[UILabel alloc] init];
    _status.font = [JFTheme fontOfSize:28 weight:JFFontWeightRegular];
    _status.textColor = [JFTheme secondaryTextColor];
    _status.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_status];
    _list = [[JFListView alloc] init];
    [self.view addSubview:_list];
    [self rebuildRows];
}

- (void)viewDidLayoutSubviews {
    CGRect b = self.view.bounds;
    CGFloat x = 140, w = b.size.width - 2 * x;
    _heading.frame = CGRectMake(x, 110, w, 70);
    _status.frame = CGRectMake(x, 196, w, 40);
    _list.frame = CGRectMake(x, 270, w, b.size.height - 270 - 80);
}

- (void)viewWillAppear {
    if (!_searched) {
        _searched = YES;
        [self search];
    }
}

- (void)search {
    if (_searching) return;
    _searching = YES;
    _status.text = @"Looking for servers on your network…";
    __weak JFServerScreen *weakSelf = self;
    [JFServerDiscovery discoverWithTimeout:kDiscoveryTimeout completion:^(NSArray *servers) {
        JFServerScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_searching = NO;
        strongSelf->_servers = servers;
        strongSelf->_status.text = servers.count
            ? [NSString stringWithFormat:@"Found %lu server%@ on your network.", (unsigned long)servers.count,
                                         servers.count == 1 ? @"" : @"s"]
            : @"No server answered. Enter its address, or check that it is on the same network.";
        [strongSelf rebuildRows];
    }];
}

- (void)rebuildRows {
    NSMutableArray *rows = [NSMutableArray array];
    JFSettings *settings = [JFSettings shared];
    __weak JFServerScreen *weakSelf = self;
    BOOL currentListed = NO;
    for (NSDictionary *server in _servers) {
        BOOL current = [server[@"Id"] isEqualToString:settings.serverId ?: @""] ||
                       [server[@"Address"] isEqualToString:settings.serverURL ?: @""];
        currentListed = currentListed || current;
        JFListRow *row = [JFListRow rowWithTitle:server[@"Name"] detail:server[@"Address"] value:current ? @"In use" : nil];
        row.valueHighlighted = YES;
        NSString *address = server[@"Address"];
        row.action = ^{ [weakSelf connectTo:address fromEntry:nil]; };
        [rows addObject:row];
    }
    if (settings.serverURL && !currentListed) {
        JFListRow *row = [JFListRow rowWithTitle:settings.serverName ?: @"Current server" detail:settings.serverURL
                                           value:@"In use"];
        row.valueHighlighted = YES;
        NSString *address = settings.serverURL;
        row.action = ^{ [weakSelf connectTo:address fromEntry:nil]; };
        [rows addObject:row];
    }
    JFListRow *manual = [JFListRow rowWithTitle:@"Enter an address…"
                                         detail:@"For example 192.168.1.10 or jellyfin.example.com:8096" value:nil];
    manual.action = ^{ [weakSelf enterAddress]; };
    [rows addObject:manual];
    JFListRow *again = [JFListRow rowWithTitle:@"Search again" detail:nil value:nil];
    again.action = ^{ [weakSelf search]; };
    [rows addObject:again];
    _list.rows = rows;
}

- (void)enterAddress {
    JFSettings *settings = [JFSettings shared];
    NSString *current = settings.serverURL ?: @"";
    if ([current hasPrefix:@"http://"]) current = [current substringFromIndex:7];
    __weak JFServerScreen *weakSelf = self;
    [JFTextEntry pushWithTitle:@"Server Address" label:@"Address" text:current
                      footnote:@"For example 192.168.1.10 or jellyfin.example.com. Jellyfin's port 8096 is added "
                               @"if you leave it out."
                        onDone:^(JFTextEntry *entry, NSString *text) {
        [weakSelf connectTo:text fromEntry:entry];
    }];
}

- (void)connectTo:(NSString *)address fromEntry:(JFTextEntry *)entry {
    if (_connecting) return;
    _connecting = YES;
    [entry setFootnote:[NSString stringWithFormat:@"Connecting to %@…", address]];
    _status.text = [NSString stringWithFormat:@"Connecting to %@…", address];
    __weak JFServerScreen *weakSelf = self;
    [[JFAPIClient shared] checkServerAddress:address completion:^(NSString *url, NSDictionary *info, NSError *error) {
        JFServerScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_connecting = NO;
        if (error) {
            [entry setFootnote:error.localizedDescription];
            strongSelf->_status.text = error.localizedDescription;
            return;
        }
        JFUseServer(url, info);
        [strongSelf rebuildRows];
        if (entry) {
            // Back to this screen first, so onChosen finds it on top.
            [entry dismiss];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf chosen];
            });
        } else {
            [strongSelf chosen];
        }
    }];
}

- (void)chosen {
    if (_onChosen) {
        _onChosen(self);
    } else {
        [self popScreen];
    }
}

- (BOOL)handlesButton:(JFRemoteButton)button {
    return button != JFRemoteButtonMenu;
}

- (BOOL)handleButton:(JFRemoteButton)button {
    switch (button) {
        case JFRemoteButtonUp:
        case JFRemoteButtonDown:
            [_list moveFocus:button == JFRemoteButtonDown ? 1 : -1];
            return YES;
        case JFRemoteButtonSelect:
        case JFRemoteButtonPlayPause:
            if (!_connecting && _list.focusedRow.action) _list.focusedRow.action();
            return YES;
        case JFRemoteButtonMenu:
            return NO;
        default:
            return YES;
    }
}

@end
