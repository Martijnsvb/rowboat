#import "JFAboutScreen.h"
#import "JFHelloScreen.h"
#import "JFAPIClient.h"
#import "JFListView.h"
#import "JFSettings.h"
#import "JFTheme.h"
#import "JFLog.h"
#import <ifaddrs.h>
#import <arpa/inet.h>
#import <net/if.h>
#import <mach/mach.h>
#import <sys/sysctl.h>

/// Shown as the developer.
static NSString *const kJFDeveloper = @"Martijnsvb";
static NSString *const kJFProjectLine = @"A native Jellyfin client for the Apple TV 3.";

/// When the bundle was loaded: how long the app has been running.
static NSDate *JFLoadTime(void) {
    static NSDate *loaded;
    if (!loaded) loaded = [NSDate date];
    return loaded;
}
__attribute__((constructor)) static void JFRememberLoadTime(void) { JFLoadTime(); }

/// The installed package version ("0.0.1-49+debug"), from dpkg's database.
static NSString *JFPackageVersion(void) {
    NSString *status = [NSString stringWithContentsOfFile:@"/var/lib/dpkg/status" encoding:NSUTF8StringEncoding error:NULL];
    for (NSString *record in [status componentsSeparatedByString:@"\n\n"]) {
        if ([record rangeOfString:@"Package: org.rowboat.appliance\n"].location != 0) continue;
        for (NSString *line in [record componentsSeparatedByString:@"\n"]) {
            if ([line hasPrefix:@"Version: "]) return [line substringFromIndex:9];
        }
    }
    return nil;
}

static NSString *JFVersionText(void) {
    NSString *shortVersion = [[NSBundle bundleForClass:[JFAboutScreen class]]
                                 objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?";
    NSString *package = JFPackageVersion();
    NSString *build = nil;
    NSRange dash = [package rangeOfString:@"-"];
    if (dash.location != NSNotFound) {
        build = [package substringFromIndex:dash.location + 1];          // "49+debug"
        build = [build stringByReplacingOccurrencesOfString:@"+" withString:@", "];
    }
    return build ? [NSString stringWithFormat:@"%@ (build %@)", shortVersion, build] : shortVersion;
}

static NSString *JFMachine(void) {
    size_t size = 0;
    sysctlbyname("hw.machine", NULL, &size, NULL, 0);
    if (!size) return @"?";
    char *name = malloc(size);
    sysctlbyname("hw.machine", name, &size, NULL, 0);
    NSString *machine = [NSString stringWithUTF8String:name];
    free(name);
    return machine;
}

/// "192.168.1.20 (Wi-Fi)" for the first active IPv4 interface.
static NSString *JFNetworkAddress(void) {
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0) return @"Unknown";
    NSString *result = nil;
    for (struct ifaddrs *i = list; i && !result; i = i->ifa_next) {
        if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET || !(i->ifa_flags & IFF_UP) || (i->ifa_flags & IFF_LOOPBACK)) {
            continue;
        }
        NSString *name = [NSString stringWithUTF8String:i->ifa_name];
        if (![name hasPrefix:@"en"]) continue;
        char buffer[INET_ADDRSTRLEN];
        inet_ntop(AF_INET, &((struct sockaddr_in *)i->ifa_addr)->sin_addr, buffer, sizeof buffer);
        // On the Apple TV 3, en0 is Ethernet and en1 Wi-Fi.
        NSString *kind = [name isEqualToString:@"en0"] ? @"Ethernet" : @"Wi-Fi";
        result = [NSString stringWithFormat:@"%s (%@)", buffer, kind];
    }
    freeifaddrs(list);
    return result ?: @"Not connected";
}

static NSString *JFMemoryText(void) {
    struct task_basic_info info;
    mach_msg_type_number_t count = TASK_BASIC_INFO_COUNT;
    double used = 0;
    if (task_info(mach_task_self(), TASK_BASIC_INFO, (task_info_t)&info, &count) == KERN_SUCCESS) {
        used = info.resident_size / 1048576.0;
    }
    vm_statistics_data_t vm;
    count = HOST_VM_INFO_COUNT;
    double available = 0;
    vm_size_t page = 0;
    host_page_size(mach_host_self(), &page);
    if (host_statistics(mach_host_self(), HOST_VM_INFO, (host_info_t)&vm, &count) == KERN_SUCCESS) {
        available = (double)(vm.free_count + vm.inactive_count) * page / 1048576.0;
    }
    double total = [NSProcessInfo processInfo].physicalMemory / 1048576.0;
    return [NSString stringWithFormat:@"%.0f MB used · %.0f of %.0f MB free", used, available, total];
}

static NSString *JFDurationText(NSTimeInterval seconds) {
    long s = (long)seconds;
    if (s < 3600) return [NSString stringWithFormat:@"%ld min", s / 60];
    if (s < 86400) return [NSString stringWithFormat:@"%ld h %ld min", s / 3600, (s % 3600) / 60];
    return [NSString stringWithFormat:@"%ld d %ld h", s / 86400, (s % 86400) / 3600];
}

static NSString *JFLogText(void) {
    NSString *path = @"/var/mobile/Library/Logs/Rowboat.log";
    unsigned long long size = [[[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL] fileSize];
    return [NSString stringWithFormat:@"%.0f KB", size / 1024.0];
}

@implementation JFAboutScreen {
    UILabel *_heading;
    UILabel *_subheading;
    UILabel *_hint;
    JFListView *_list;
    NSString *_serverVersion;
    BOOL _askedServer;
}

- (instancetype)init {
    if ((self = [super init])) {
        self.title = @"About";
    }
    return self;
}

- (UILabel *)addLabelWithSize:(CGFloat)size weight:(JFFontWeight)weight color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.font = [JFTheme fontOfSize:size weight:weight];
    label.textColor = color;
    label.backgroundColor = [UIColor clearColor];
    [self.view addSubview:label];
    return label;
}

- (void)viewDidLoad {
    self.view.backgroundColor = [JFTheme backgroundColor];
    _heading = [self addLabelWithSize:56 weight:JFFontWeightBold color:[JFTheme primaryTextColor]];
    _heading.text = @"About";
    _subheading = [self addLabelWithSize:30 weight:JFFontWeightRegular color:[JFTheme secondaryTextColor]];
    _subheading.text = [NSString stringWithFormat:@"Rowboat · %@", kJFProjectLine];
    _list = [[JFListView alloc] init];
    [self.view addSubview:_list];
    _hint = [self addLabelWithSize:26 weight:JFFontWeightRegular color:[JFTheme secondaryTextColor]];
    _hint.text = @"Up/Down: scroll   ·   Menu: back";
}

- (void)viewDidLayoutSubviews {
    CGRect b = self.view.bounds;
    CGFloat x = 140, w = b.size.width - 2 * x;
    _heading.frame = CGRectMake(x, 90, w, 70);
    _subheading.frame = CGRectMake(x, 168, w, 40);
    _list.frame = CGRectMake(x, 240, w, b.size.height - 240 - 150);
    _hint.frame = CGRectMake(x, b.size.height - 110, w, 36);
}

- (void)viewWillAppear {
    [self rebuildRows];
    if (!_askedServer && [JFSettings shared].serverURL) {
        _askedServer = YES;
        __weak JFAboutScreen *weakSelf = self;
        [[JFAPIClient shared] checkServerAddress:[JFSettings shared].serverURL
                                      completion:^(NSString *url, NSDictionary *info, NSError *error) {
            JFAboutScreen *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf->_serverVersion = error ? @"not reachable" : [info[@"Version"] description];
            [strongSelf rebuildRows];
        }];
    }
}

- (void)rebuildRows {
    JFSettings *settings = [JFSettings shared];
    UIDevice *device = [UIDevice currentDevice];
    UIScreen *screen = [UIScreen mainScreen];
#ifdef DEBUG
    NSString *buildKind = @"Debug build";
#else
    NSString *buildKind = @"Release build";
#endif
    NSString *serverValue = settings.serverName ?: @"None";
    if (settings.serverURL && _serverVersion) {
        serverValue = [NSString stringWithFormat:@"%@ · %@%@", serverValue,
                       [_serverVersion isEqualToString:@"not reachable"] ? @"" : @"Jellyfin ", _serverVersion];
    }
    NSMutableArray *rows = [NSMutableArray arrayWithArray:@[
        [JFListRow rowWithTitle:@"Version" detail:nil value:JFVersionText()],
        [JFListRow rowWithTitle:@"Built" detail:nil
                          value:[NSString stringWithFormat:@"%s %.5s · %@", __DATE__, __TIME__, buildKind]],
        [JFListRow rowWithTitle:@"Developer" detail:nil value:kJFDeveloper],
        [JFListRow rowWithTitle:@"Server" detail:settings.serverURL value:serverValue],
        [JFListRow rowWithTitle:@"Signed in as" detail:nil value:settings.isSignedIn ? settings.userName : @"Not signed in"],
        [JFListRow rowWithTitle:@"Streaming quality" detail:nil
                          value:[NSString stringWithFormat:@"Up to %ld Mbps", (long)(settings.maxBitrate / 1000000)]],
        [JFListRow rowWithTitle:@"Apple TV" detail:nil
                          value:[NSString stringWithFormat:@"%@ · iOS %@", JFMachine(), device.systemVersion]],
        [JFListRow rowWithTitle:@"Screen" detail:nil
                          value:[NSString stringWithFormat:@"%.0f × %.0f", screen.bounds.size.width * screen.scale,
                                 screen.bounds.size.height * screen.scale]],
        [JFListRow rowWithTitle:@"Network" detail:nil value:JFNetworkAddress()],
        [JFListRow rowWithTitle:@"Memory" detail:nil value:JFMemoryText()],
        [JFListRow rowWithTitle:@"Running for" detail:nil value:JFDurationText(-[JFLoadTime() timeIntervalSinceNow])],
        [JFListRow rowWithTitle:@"Device ID" detail:settings.deviceId value:nil],  // as the server's Devices page lists it
        [JFListRow rowWithTitle:@"Log" detail:@"/var/mobile/Library/Logs/Rowboat.log" value:JFLogText()],
    ]];
    __weak JFAboutScreen *weakSelf = self;
    JFListRow *remote = [JFListRow rowWithTitle:@"Remote test" detail:@"Shows which button the app receives." value:@"Open"];
    remote.action = ^{ [weakSelf pushScreen:[[JFHelloScreen alloc] init]]; };
    [rows addObject:remote];
    NSInteger focus = _list.focus;
    _list.rows = rows;
    _list.focus = focus;
    [_list refresh];
}

- (BOOL)handlesButton:(JFRemoteButton)button {
    return button != JFRemoteButtonMenu;
}

- (BOOL)handleButton:(JFRemoteButton)button {
    switch (button) {
        case JFRemoteButtonUp:
        case JFRemoteButtonDown:
            [_list moveFocus:button == JFRemoteButtonUp ? -1 : 1];
            return YES;
        case JFRemoteButtonSelect:
        case JFRemoteButtonPlayPause:
            if (_list.focusedRow.action) _list.focusedRow.action();
            return YES;
        default:
            return button != JFRemoteButtonMenu;
    }
}

@end
