#import "JFQuickConnectScreen.h"
#import "JFAPIClient.h"
#import "JFSettings.h"
#import "JFTheme.h"
#import "JFLog.h"

static const NSTimeInterval kPollInterval = 3;
static const NSInteger kMaxPolls = 200;  // ~10 minutes, then the code is likely expired

@implementation JFQuickConnectScreen {
    UILabel *_heading;
    UILabel *_code;
    UILabel *_instructions;
    UILabel *_status;
    NSString *_secret;
    NSInteger _polls;
    BOOL _active;
    BOOL _canRetry;     // a failed request or an expired code: Select starts over
    BOOL _done;
}

- (instancetype)init {
    if ((self = [super init])) {
        self.title = @"Sign In";
    }
    return self;
}

- (UILabel *)label:(CGFloat)size weight:(JFFontWeight)weight color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.font = [JFTheme fontOfSize:size weight:weight];
    label.textColor = color;
    label.backgroundColor = [UIColor clearColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    [self.view addSubview:label];
    return label;
}

- (void)viewDidLoad {
    self.view.backgroundColor = [JFTheme backgroundColor];
    _heading = [self label:44 weight:JFFontWeightMedium color:[JFTheme primaryTextColor]];
    _heading.text = self.notice ?: @"Sign in with Quick Connect";
    _code = [self label:150 weight:JFFontWeightBold color:[JFTheme accentColor]];
    _code.text = @"······";
    _instructions = [self label:30 weight:JFFontWeightRegular color:[JFTheme secondaryTextColor]];
    _instructions.text = [NSString stringWithFormat:
        @"On a phone or computer, open Jellyfin at %@,\ngo to your profile > Quick Connect, and enter this code.",
        [JFSettings shared].serverURL ?: @"your server"];
    _status = [self label:26 weight:JFFontWeightRegular color:[JFTheme secondaryTextColor]];
}

- (NSString *)waitingText {
    JFSettings *settings = [JFSettings shared];
    return settings.isSignedIn
        ? [NSString stringWithFormat:@"Signed in as %@. Approving this code switches the user.", settings.userName]
        : @"Waiting for approval…";
}

- (void)viewDidLayoutSubviews {
    CGRect b = self.view.bounds;
    CGFloat w = b.size.width * 0.8, x = (b.size.width - w) / 2;
    _heading.frame = CGRectMake(x, b.size.height * 0.18, w, 60);
    _code.frame = CGRectMake(x, b.size.height * 0.30, w, 180);
    _instructions.frame = CGRectMake(x, b.size.height * 0.52, w, 100);
    _status.frame = CGRectMake(x, b.size.height * 0.72, w, 40);
}

- (void)viewWillAppear {
    _active = YES;
    if (!_secret && !_done) {
        [self start];
    }
}

- (void)viewDidDisappear {
    _active = NO;
}

- (BOOL)handlesButton:(JFRemoteButton)button {
    return _canRetry && (button == JFRemoteButtonSelect || button == JFRemoteButtonPlayPause);
}

- (BOOL)handleButton:(JFRemoteButton)button {
    if (_canRetry && (button == JFRemoteButtonSelect || button == JFRemoteButtonPlayPause)) {
        _code.text = @"";
        [self start];
        return YES;
    }
    return NO;
}

- (void)start {
    if (![JFSettings shared].serverURL) {
        _status.text = @"No server configured.";
        return;
    }
    _canRetry = NO;
    _secret = nil;
    _polls = 0;
    _status.text = @"Requesting a code…";
    __weak JFQuickConnectScreen *weakSelf = self;
    [[JFAPIClient shared] quickConnectInitiate:^(NSDictionary *json, NSError *error) {
        JFQuickConnectScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            NSString *reason = error.code == 401 && [error.domain isEqualToString:JFAPIErrorDomain]
                ? @"Quick Connect is turned off on this server (Dashboard > General)."
                : [[JFAPIClient messageForError:error] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
            strongSelf->_status.text = [reason stringByAppendingString:@" Press Select to try again."];
            strongSelf->_canRetry = YES;
            return;
        }
        strongSelf->_secret = json[@"Secret"];
        strongSelf->_code.text = json[@"Code"];
        strongSelf->_status.text = [strongSelf waitingText];
        JFLogDebug(@"quick connect code %@", json[@"Code"]);
        [strongSelf schedulePoll];
    }];
}

- (void)schedulePoll {
    __weak JFQuickConnectScreen *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kPollInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf poll];
    });
}

- (void)poll {
    if (!_active || _done || !_secret) {
        return;
    }
    if (++_polls > kMaxPolls) {
        _status.text = @"The code expired. Press Select for a new one.";
        _canRetry = YES;
        return;
    }
    __weak JFQuickConnectScreen *weakSelf = self;
    [[JFAPIClient shared] quickConnectState:_secret completion:^(NSDictionary *json, NSError *error) {
        JFQuickConnectScreen *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_done) return;
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"Authenticated"] boolValue]) {
            [strongSelf finish];
        } else {
            [strongSelf schedulePoll];
        }
    }];
}

- (void)finish {
    _done = YES;
    _status.text = @"Approved. Signing in…";
    __weak JFQuickConnectScreen *weakSelf = self;
    [[JFAPIClient shared] authenticateWithQuickConnect:_secret completion:^(id json, NSError *error) {
        JFQuickConnectScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (error) {
            strongSelf->_done = NO;
            strongSelf->_secret = nil;
            strongSelf->_status.text = [NSString stringWithFormat:@"Sign-in failed: %@", error.localizedDescription];
            return;
        }
        strongSelf->_status.text = [NSString stringWithFormat:@"Signed in as %@.", [JFSettings shared].userName];
        if (strongSelf.onSignedIn) {
            strongSelf.onSignedIn(strongSelf);
        } else {
            [strongSelf popScreen];
        }
    }];
}

@end
