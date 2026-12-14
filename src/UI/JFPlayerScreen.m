#import "JFPlayerScreen.h"
#import "JFAPIClient.h"
#import "JFDeviceProfile.h"
#import "JFSettings.h"
#import "JFTheme.h"
#import "JFTracks.h"
#import "JFControls.h"
#import "JFItem.h"
#import "JFLog.h"
#import <AVFoundation/AVFoundation.h>

static void *kStatusContext = &kStatusContext;
static const NSTimeInterval kProgressInterval = 10;   // server progress reports
static const NSTimeInterval kOverlayTimeout = 5;      // info overlay fades after this while playing
static const NSTimeInterval kScrubCommitDelay = 1.0;  // seek once Left/Right rest this long
static const NSTimeInterval kUpNextCountdown = 10;    // after the episode (setting off)
static const NSTimeInterval kUpNextLead = 60;         // before the end (setting on)

static NSString *JFFormatTime(double seconds) {
    if (!isfinite(seconds) || seconds < 0) {
        return @"--:--";
    }
    long s = (long)seconds;
    return s >= 3600 ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", s / 3600, (s / 60) % 60, s % 60]
                     : [NSString stringWithFormat:@"%ld:%02ld", s / 60, s % 60];
}

/// Sets text only when it changed: every new string re-renders the label.
static void JFSetText(UILabel *label, NSString *text) {
    if (![label.text ?: @"" isEqualToString:text ?: @""]) {
        label.text = text;
    }
}

typedef NS_ENUM(NSInteger, JFMessageKind) {
    JFMessageNone,
    JFMessageLoading,  // spinner: the stream starts, stalls or seeks
    JFMessageWait,     // spinner: waiting for the server to extract subtitles
    JFMessageError,    // text, stays until the user leaves
};

@interface JFPlayerView : UIView
@end

/// A loading spinner: 12 bars fading round a circle, turned by Core Animation
/// (no work for the CPU while it spins).
@interface JFSpinner : UIView
@property (nonatomic, readonly) BOOL isAnimating;
- (void)startAnimating;
- (void)stopAnimating;
@end

@implementation JFSpinner

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.hidden = YES;
        CGFloat size = frame.size.width, barW = size * 0.09, barH = size * 0.28;
        for (int i = 0; i < 12; i++) {
            CALayer *bar = [CALayer layer];
            bar.bounds = CGRectMake(0, 0, barW, barH);
            bar.cornerRadius = barW / 2;
            bar.backgroundColor = [UIColor colorWithWhite:1 alpha:0.25 + 0.75 * i / 11.0].CGColor;
            bar.anchorPoint = CGPointMake(0.5, (size / 2) / barH);
            bar.position = CGPointMake(size / 2, size / 2);
            bar.transform = CATransform3DMakeRotation(2 * M_PI * i / 12, 0, 0, 1);
            [self.layer addSublayer:bar];
        }
    }
    return self;
}

- (void)startAnimating {
    if (_isAnimating) return;
    _isAnimating = YES;
    self.hidden = NO;
    // Steps of 1/12 turn, like the system spinner.
    CAKeyframeAnimation *spin = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"];
    NSMutableArray *values = [NSMutableArray array];
    for (int i = 0; i <= 12; i++) [values addObject:@(2 * M_PI * i / 12)];
    spin.values = values;
    spin.calculationMode = kCAAnimationDiscrete;
    spin.duration = 1.0;
    spin.repeatCount = HUGE_VALF;
    [self.layer addAnimation:spin forKey:@"spin"];
}

- (void)stopAnimating {
    if (!_isAnimating) return;
    _isAnimating = NO;
    self.hidden = YES;
    [self.layer removeAnimationForKey:@"spin"];
}

@end

@implementation JFPlayerView
+ (Class)layerClass {
    return [AVPlayerLayer class];
}
@end

@implementation JFPlayerScreen {
    // What is playing
    NSDictionary *_item;
    AVPlayer *_player;
    AVPlayerItem *_playerItem;
    NSString *_playSessionId;
    NSString *_mediaSourceId;
    NSString *_playMethod;
    double _resumeSeconds;
    double _startSeconds;      // < 0: use the item's saved position
    NSInteger _audioIndex;     // requested streams (JFTrackAuto: the server's default)
    NSInteger _subtitleIndex;
    JFTrackSet *_tracks;       // of the media source being played
    NSInteger _attempt;        // bumped per stream: drops stale callbacks
    NSDictionary *_nextEpisode;

    // State
    BOOL _started;
    BOOL _reportedStart;
    BOOL _stopped;
    BOOL _seeking;
    double _seekTarget;        // where the seek under way is going
    BOOL _scrubbing;
    double _scrubTarget;
    NSDate *_lastScrubInput;
    NSDate *_scrubHoldStart;   // when the current Left/Right hold began
    NSDate *_lastProgress;
    NSDate *_overlayShownAt;
    BOOL _overlayVisible;
    NSDate *_upNextStart;      // non-nil while the Up Next card counts down after an episode
    BOOL _upNextEarly;         // the card is up during the last minute (setting on)
    BOOL _upNextDismissed;     // Menu hid the last-minute card
    JFMessageKind _messageKind;
    NSTimer *_uiTimer;

    // Views
    JFPlayerView *_videoView;
    UIView *_overlay;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    UILabel *_tracksLabel;
    UIView *_barTrack;
    UIView *_barBuffered;
    UIView *_barPlayed;
    UIView *_barKnob;
    UILabel *_elapsedLabel;
    UILabel *_remainingLabel;
    UIView *_pauseBadge;
    UILabel *_messageLabel;
    JFSpinner *_spinner;
    UIView *_upNextCard;
    UILabel *_upNextTitle;
    UILabel *_upNextCountdown;
    UILabel *_upNextHint;
    UILabel *_upNextHeading;
    BOOL _upNextCompact;       // the smaller, see-through card shown during the episode
    JFOptionPanel *_panel;
    NSInteger _panelAudio;     // choices made in the open panel
    NSInteger _panelSubtitle;
}

- (instancetype)initWithItem:(NSDictionary *)item {
    return [self initWithItem:item startSeconds:-1];
}

- (instancetype)initWithItem:(NSDictionary *)item startSeconds:(double)startSeconds {
    return [self initWithItem:item startSeconds:startSeconds audioIndex:JFTrackAuto subtitleIndex:JFTrackAuto];
}

- (instancetype)initWithItem:(NSDictionary *)item startSeconds:(double)startSeconds
                  audioIndex:(NSInteger)audioIndex subtitleIndex:(NSInteger)subtitleIndex {
    if ((self = [super init])) {
        _item = item;
        _startSeconds = startSeconds;
        _audioIndex = audioIndex;
        _subtitleIndex = subtitleIndex;
        self.title = @"Now Playing";
    }
    return self;
}

// ================================================================ views

- (UILabel *)label:(CGFloat)size weight:(JFFontWeight)weight color:(UIColor *)color in:(UIView *)parent {
    UILabel *label = [[UILabel alloc] init];
    label.font = [JFTheme fontOfSize:size weight:weight];
    label.textColor = color;
    label.backgroundColor = [UIColor clearColor];
    [parent addSubview:label];
    return label;
}

- (UIView *)bar:(UIColor *)color in:(UIView *)parent {
    UIView *bar = [[UIView alloc] init];
    bar.backgroundColor = color;
    bar.layer.cornerRadius = 4;  // no clipping: just a rounded fill
    [parent addSubview:bar];
    return bar;
}

- (void)viewDidLoad {
    self.view.backgroundColor = [UIColor blackColor];
    _videoView = [[JFPlayerView alloc] init];
    _videoView.backgroundColor = [UIColor blackColor];
    ((AVPlayerLayer *)_videoView.layer).videoGravity = AVLayerVideoGravityResizeAspect;
    [self.view addSubview:_videoView];

    // Info overlay along the bottom.
    _overlay = [[UIView alloc] init];
    _overlay.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
    _overlay.alpha = 0;
    [self.view addSubview:_overlay];
    UIColor *primary = [JFTheme primaryTextColor], *secondary = [JFTheme secondaryTextColor];
    _titleLabel = [self label:40 weight:JFFontWeightMedium color:primary in:_overlay];
    _subtitleLabel = [self label:28 weight:JFFontWeightRegular color:secondary in:_overlay];
    _tracksLabel = [self label:24 weight:JFFontWeightRegular color:secondary in:_overlay];
    _tracksLabel.textAlignment = NSTextAlignmentRight;
    _barTrack = [self bar:[UIColor colorWithWhite:1 alpha:0.22] in:_overlay];
    _barBuffered = [self bar:[UIColor colorWithWhite:1 alpha:0.4] in:_overlay];
    _barPlayed = [self bar:[UIColor whiteColor] in:_overlay];
    _barKnob = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 26, 26)];
    _barKnob.backgroundColor = [UIColor whiteColor];
    _barKnob.layer.cornerRadius = 13;
    _barKnob.hidden = YES;
    [_overlay addSubview:_barKnob];
    _elapsedLabel = [self label:30 weight:JFFontWeightMedium color:primary in:_overlay];
    _remainingLabel = [self label:30 weight:JFFontWeightRegular color:secondary in:_overlay];
    _remainingLabel.textAlignment = NSTextAlignmentRight;

    // Pause sign in the middle of the picture.
    _pauseBadge = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 150, 150)];
    _pauseBadge.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    _pauseBadge.layer.cornerRadius = 24;
    for (int i = 0; i < 2; i++) {
        UIView *stripe = [[UIView alloc] initWithFrame:CGRectMake(i ? 84 : 42, 38, 24, 74)];
        stripe.backgroundColor = [UIColor whiteColor];
        stripe.layer.cornerRadius = 5;
        [_pauseBadge addSubview:stripe];
    }
    _pauseBadge.hidden = YES;
    [self.view addSubview:_pauseBadge];

    _messageLabel = [self label:34 weight:JFFontWeightRegular color:primary in:self.view];
    _messageLabel.textAlignment = NSTextAlignmentCenter;
    _messageLabel.numberOfLines = 0;
    _messageLabel.hidden = YES;
    _spinner = [[JFSpinner alloc] initWithFrame:CGRectMake(0, 0, 80, 80)];
    [self.view addSubview:_spinner];

    // Up Next card, bottom right.
    _upNextCard = [[UIView alloc] init];
    _upNextCard.hidden = YES;
    [self.view addSubview:_upNextCard];
    _upNextHeading = [self label:24 weight:JFFontWeightMedium color:secondary in:_upNextCard];
    _upNextHeading.text = @"UP NEXT";
    _upNextTitle = [self label:36 weight:JFFontWeightMedium color:primary in:_upNextCard];
    _upNextCountdown = [self label:30 weight:JFFontWeightRegular color:primary in:_upNextCard];
    _upNextHint = [self label:24 weight:JFFontWeightRegular color:secondary in:_upNextCard];
    [self styleUpNextCard:NO];

    [self showMessage:@"Loading…" kind:JFMessageLoading];
}

- (void)viewDidLayoutSubviews {
    CGRect b = self.view.bounds;
    _videoView.frame = b;
    CGFloat pad = 96, w = b.size.width - 2 * pad, h = 236;
    _overlay.frame = CGRectMake(0, b.size.height - h, b.size.width, h);
    _titleLabel.frame = CGRectMake(pad, 26, w, 52);
    _subtitleLabel.frame = CGRectMake(pad, 82, w * 0.5, 38);
    _tracksLabel.frame = CGRectMake(pad + w * 0.5, 86, w * 0.5, 32);
    _barTrack.frame = CGRectMake(pad, 146, w, 8);
    _elapsedLabel.frame = CGRectMake(pad, 172, 500, 40);
    _remainingLabel.frame = CGRectMake(pad + w - 800, 172, 800, 40);
    _pauseBadge.center = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b) - 60);
    _messageLabel.frame = CGRectMake(pad, b.size.height * 0.3, w, b.size.height * 0.36);
    _spinner.center = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b) - 60);
    [self placeUpNextCard];
    [self updateUI];
}

- (void)viewWillAppear {
    if (!_started) {
        _started = YES;
        _uiTimer = [NSTimer timerWithTimeInterval:0.25 target:self selector:@selector(updateUI)
                                         userInfo:nil repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:_uiTimer forMode:NSRunLoopCommonModes];
        _item ? [self requestPlaybackInfo] : [self pickItem];
    }
}

- (void)viewDidDisappear {
    [self stop];
}

/// Loading and Wait show a spinner; an error shows its text.
- (void)showMessage:(NSString *)message kind:(JFMessageKind)kind {
    if (kind != _messageKind) {
        JFLog(@"player: %@", [message stringByReplacingOccurrencesOfString:@"\n" withString:@" "]);
    }
    _messageKind = kind;
    if (kind == JFMessageError) {
        [_spinner stopAnimating];
        JFSetText(_messageLabel, message);
        _messageLabel.hidden = NO;
    } else {
        _messageLabel.hidden = YES;
        if (!_spinner.isAnimating) [_spinner startAnimating];
    }
}

- (void)hideMessage {
    _messageKind = JFMessageNone;
    _messageLabel.hidden = YES;
    [_spinner stopAnimating];
}

- (void)showError:(NSString *)headline detail:(NSString *)detail {
    NSString *text = detail.length ? [NSString stringWithFormat:@"%@\n\n%@", headline, detail] : headline;
    [self showMessage:[text stringByAppendingString:@"\n\nPress Menu to go back."] kind:JFMessageError];
    [self hideOverlay];
}

/// The first line of the overlay: series or film name; the second: episode or year.
- (void)updateTitles {
    JFItem *info = [[JFItem alloc] initWithDictionary:_item ?: @{}];
    BOOL episode = [info.type isEqualToString:@"Episode"];
    _titleLabel.text = episode && info.seriesName ? info.seriesName : info.name;
    if (episode) {
        _subtitleLabel.text = info.episodeCode ? [NSString stringWithFormat:@"%@  ·  %@", info.episodeCode, info.name]
                                               : info.name;
    } else {
        _subtitleLabel.text = info.productionYear > 0 ? [NSString stringWithFormat:@"%ld", (long)info.productionYear] : nil;
    }
    _tracksLabel.text = nil;
}

// ================================================================ choosing what to play

- (void)pickItem {
    __weak JFPlayerScreen *weakSelf = self;
    [[JFAPIClient shared] resumeItemsWithLimit:1 completion:^(NSDictionary *json, NSError *error) {
        NSArray *items = [json isKindOfClass:[NSDictionary class]] ? json[@"Items"] : nil;
        if (items.count) {
            [weakSelf playItem:items[0]];
            return;
        }
        [[JFAPIClient shared] latestVideosWithLimit:1 completion:^(NSDictionary *latest, NSError *latestError) {
            NSArray *videos = [latest isKindOfClass:[NSDictionary class]] ? latest[@"Items"] : nil;
            if (videos.count) {
                [weakSelf playItem:videos[0]];
            } else {
                [weakSelf showError:@"There is nothing to play." detail:latestError.localizedDescription];
            }
        }];
    }];
}

/// Starts another item on this screen (also used for the next episode).
- (void)playItem:(NSDictionary *)item {
    _item = item;
    _startSeconds = -1;
    _audioIndex = JFTrackAuto;
    _subtitleIndex = JFTrackAuto;
    _tracks = nil;
    _mediaSourceId = nil;
    _playSessionId = nil;
    _playMethod = nil;
    _nextEpisode = nil;
    _upNextDismissed = NO;
    [self requestPlaybackInfo];
}

- (void)requestPlaybackInfo {
    NSDictionary *userData = [_item[@"UserData"] isKindOfClass:[NSDictionary class]] ? _item[@"UserData"] : nil;
    _resumeSeconds = _startSeconds >= 0 ? _startSeconds : [userData[@"PlaybackPositionTicks"] doubleValue] / JFTicksPerSecond;
    [self updateTitles];
    [self showMessage:@"Loading…" kind:JFMessageLoading];
    NSDictionary *profile = [JFDeviceProfile profileWithMaxBitrate:[JFSettings shared].maxBitrate];
    // Chosen streams. The Apple TV plays only a file's default audio track, so
    // another one means the server must remux or transcode: no direct play then.
    // Subtitles are burned in by the server, which rules out direct play by itself.
    JFTrackSet *known = _tracks ?: [JFTrackSet trackSetWithItem:_item];
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    if (known.mediaSourceId) options[@"MediaSourceId"] = known.mediaSourceId;
    if (_audioIndex != JFTrackAuto) {
        options[@"AudioStreamIndex"] = @(_audioIndex);
        if (!known || _audioIndex != known.defaultAudioIndex) options[@"EnableDirectPlay"] = @NO;
    }
    if (_subtitleIndex != JFTrackAuto) {
        options[@"SubtitleStreamIndex"] = @(_subtitleIndex);
    }
    JFLogDebug(@"player: %@: requesting audio %ld subtitles %ld", _item[@"Name"], (long)_audioIndex, (long)_subtitleIndex);
    NSInteger attempt = ++_attempt;
    __weak JFPlayerScreen *weakSelf = self;
    [[JFAPIClient shared] playbackInfoForItem:_item[@"Id"] profile:profile startTimeTicks:0 options:options
                                   completion:^(NSDictionary *json, NSError *error) {
        JFPlayerScreen *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_stopped || strongSelf->_attempt != attempt) return;
        NSArray *sources = [json isKindOfClass:[NSDictionary class]] ? json[@"MediaSources"] : nil;
        if (error || !sources.count) {
            BOOL network = [error.domain isEqualToString:NSURLErrorDomain];
            [strongSelf showError:network ? @"Can't reach the Jellyfin server." : @"The server couldn't prepare this video."
                           detail:error.localizedDescription ?: json[@"ErrorCode"]];
            return;
        }
        strongSelf->_playSessionId = json[@"PlaySessionId"];
        strongSelf->_tracks = [JFTrackSet trackSetWithMediaSource:sources[0]];
        [strongSelf startWithSource:sources[0]];
    }];
}

- (NSURL *)streamURLForSource:(NSDictionary *)source {
    JFAPIClient *api = [JFAPIClient shared];
    JFSettings *settings = [JFSettings shared];
    NSString *container = [source[@"Container"] isKindOfClass:[NSString class]] ? source[@"Container"] : @"";
    NSString *transcodingURL = [source[@"TranscodingUrl"] isKindOfClass:[NSString class]] ? source[@"TranscodingUrl"] : nil;
    BOOL mp4Family = [container rangeOfString:@"mp4"].location != NSNotFound ||
                     [container rangeOfString:@"mov"].location != NSNotFound ||
                     [container rangeOfString:@"m4v"].location != NSNotFound;

    if ([source[@"SupportsDirectPlay"] boolValue] && mp4Family) {
        _playMethod = @"DirectPlay";
        return [api URLForPath:[NSString stringWithFormat:@"/Videos/%@/stream.mp4", _item[@"Id"]]
                         query:@{@"static": @"true", @"mediaSourceId": _mediaSourceId ?: @"",
                                 @"deviceId": settings.deviceId ?: @"", @"playSessionId": _playSessionId ?: @"",
                                 @"ApiKey": settings.accessToken ?: @""}];
    }
    if (transcodingURL) {
        _playMethod = @"Transcode";
        BOOL hasKey = [transcodingURL rangeOfString:@"ApiKey=" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                      [transcodingURL rangeOfString:@"api_key=" options:NSCaseInsensitiveSearch].location != NSNotFound;
        NSString *full = [NSString stringWithFormat:@"%@%@", settings.serverURL, transcodingURL];
        if (!hasKey) {
            full = [full stringByAppendingFormat:@"%@ApiKey=%@",
                    [full rangeOfString:@"?"].location == NSNotFound ? @"?" : @"&", settings.accessToken];
        }
        return [NSURL URLWithString:full];
    }
    return nil;
}

- (void)startWithSource:(NSDictionary *)source {
    _mediaSourceId = source[@"Id"];
    NSURL *url = [self streamURLForSource:source];
    if (!url) {
        [self showError:@"This video can't be played on an Apple TV 3."
                 detail:@"The server offered no format the Apple TV can play."];
        return;
    }
#ifdef DEBUG
    NSString *safeURL = [url.absoluteString stringByReplacingOccurrencesOfString:[JFSettings shared].accessToken ?: @"\x01"
                                                                      withString:@"<token>"];
    JFLog(@"player: %@ via %@ (container %@, bitrate %@): %@", _item[@"Name"], _playMethod,
          source[@"Container"], source[@"Bitrate"], safeURL);
#else
    JFLog(@"player: starting via %@ (container %@, bitrate %@)", _playMethod, source[@"Container"], source[@"Bitrate"]);
#endif
    _tracksLabel.text = _tracks ? [NSString stringWithFormat:@"Audio: %@   ·   Subtitles: %@",
                                   [_tracks audioTitleFor:_audioIndex], [_tracks subtitleTitleFor:_subtitleIndex]] : nil;

    // An embedded text subtitle must be extracted before the server can burn it
    // in. Wait for that here (the spinner keeps turning) rather than leaving the
    // video player to time out on a stream that produces nothing for minutes.
    JFTrack *subtitle = [_tracks subtitleTrackFor:_subtitleIndex];
    if (subtitle.embeddedText && [_playMethod isEqualToString:@"Transcode"] && _tracks.mediaSourceId) {
        NSInteger attempt = _attempt;
        __weak JFPlayerScreen *weakSelf = self;
        [self showMessage:@"waiting for subtitles" kind:JFMessageWait];
        [[JFAPIClient shared] prepareSubtitleForItem:_item[@"Id"] mediaSource:_tracks.mediaSourceId index:subtitle.index
                                          completion:^(BOOL ok) {
            JFPlayerScreen *strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_stopped || strongSelf->_attempt != attempt) return;
            [strongSelf showMessage:@"Loading…" kind:JFMessageLoading];
            [strongSelf playURL:url];  // if extraction failed, try anyway: the server may still manage
        }];
        return;
    }
    [self playURL:url];
}

// ================================================================ playback

- (void)playURL:(NSURL *)url {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:@{
        @"AVURLAssetHTTPHeaderFieldsKey": @{@"Authorization": [[JFAPIClient shared] authorizationHeader]}}];
    _playerItem = [AVPlayerItem playerItemWithAsset:asset];
    [_playerItem addObserver:self forKeyPath:@"status" options:0 context:kStatusContext];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(itemDidEnd:) name:AVPlayerItemDidPlayToEndTimeNotification object:_playerItem];
    [nc addObserver:self selector:@selector(itemFailed:) name:AVPlayerItemFailedToPlayToEndTimeNotification object:_playerItem];
    _player = [AVPlayer playerWithPlayerItem:_playerItem];
    ((AVPlayerLayer *)_videoView.layer).player = _player;
    [self showOverlay];
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != kStatusContext) {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_stopped || object != self->_playerItem) return;
        AVPlayerItemStatus status = self->_playerItem.status;
        if (status == AVPlayerItemStatusReadyToPlay && !self->_reportedStart) {
            JFLog(@"player: ready, duration %.0fs, resuming at %.0fs", CMTimeGetSeconds(self->_playerItem.duration),
                  self->_resumeSeconds);
            if (self->_resumeSeconds > 5) {
                [self seekTo:self->_resumeSeconds];
            }
            [self->_player play];
            [self report:@"start"];
            self->_reportedStart = YES;
            [self fetchNextEpisode];
        } else if (status == AVPlayerItemStatusFailed) {
            NSString *reason = self->_playerItem.error.localizedDescription;
            [self logErrors];
            [self teardownPlayer];
            [self showError:@"This video couldn't be played." detail:reason];
        }
    });
}

- (void)itemDidEnd:(NSNotification *)note {
    JFLog(@"player: reached end");
    if (!_nextEpisode) {
        [self popScreen];  // viewDidDisappear -> stop
        return;
    }
    BOOL early = _upNextEarly;
    [self finishCurrentItem];  // reports the end: the server marks it watched
    if (early) {
        [self playNextEpisode];  // the last-minute card already counted down
    } else {
        [self showUpNext];
    }
}

- (void)itemFailed:(NSNotification *)note {
    NSError *error = note.userInfo[AVPlayerItemFailedToPlayToEndTimeErrorKey];
    [self logErrors];
    [self showError:@"Playback stopped." detail:error.localizedDescription];
}

- (void)logErrors {
    JFLog(@"player error: %@", _playerItem.error);
    for (AVPlayerItemErrorLogEvent *event in _playerItem.errorLog.events) {
        JFLog(@"player errorLog: %ld %@ %@", (long)event.errorStatusCode, event.errorDomain, event.errorComment);
    }
}

- (double)position {
    double seconds = _player ? CMTimeGetSeconds(_player.currentTime) : 0;
    return isfinite(seconds) ? MAX(0, seconds) : 0;
}

- (double)duration {
    double seconds = _playerItem ? CMTimeGetSeconds(_playerItem.duration) : NAN;
    if (isfinite(seconds) && seconds > 0) return seconds;
    long long ticks = [_item[@"RunTimeTicks"] longLongValue];
    return ticks > 0 ? (double)ticks / JFTicksPerSecond : NAN;
}

/// The position the user should see: the scrub marker, the seek under way, or the playhead.
- (double)shownPosition {
    return _scrubbing ? _scrubTarget : _seeking ? _seekTarget : self.position;
}

- (void)seekTo:(double)seconds {
    double duration = self.duration;
    if (isfinite(duration)) seconds = MIN(seconds, duration - 3);
    seconds = MAX(0, seconds);
    JFLogDebug(@"player: seek %@ -> %@", JFFormatTime(self.position), JFFormatTime(seconds));
    _seeking = YES;
    _seekTarget = seconds;
    NSInteger attempt = _attempt;
    __weak JFPlayerScreen *weakSelf = self;
    [_player seekToTime:CMTimeMakeWithSeconds(seconds, 600) completionHandler:^(BOOL finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            JFPlayerScreen *strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_attempt != attempt) return;
            strongSelf->_seeking = NO;
            if (strongSelf->_reportedStart) [strongSelf report:@"progress"];
        });
    }];
}

// ================================================================ the UI loop

/// Runs 4x a second: bar, times, clock, overlay fading, scrub commit,
/// loading indicator, Up Next countdown and progress reports.
- (void)updateUI {
    [self updateUIFull:YES];
}

/// `full` NO (after a key press): skip what asks the player item for its state,
/// which can block the main thread for a while on this single-core CPU.
- (void)updateUIFull:(BOOL)full {
    if (_stopped) return;
    NSDate *now = [NSDate date];

    if (_upNextStart) {
        double left = kUpNextCountdown + [_upNextStart timeIntervalSinceNow];
        if (left <= 0) {
            [self playNextEpisode];
            return;
        }
        JFSetText(_upNextCountdown, [NSString stringWithFormat:@"Starting in %.0f s", ceil(left)]);
    }

    // Scrubbing: seek once the arrows have rested.
    if (full && _scrubbing && -[_lastScrubInput timeIntervalSinceNow] >= kScrubCommitDelay) {
        [self commitScrub];
    }

    double duration = self.duration;
    double position = self.shownPosition;
    BOOL playing = _player && _player.rate > 0;

    // Loading: before the first frame, while seeking, or when the buffer ran dry.
    BOOL stalled = _player && (!_reportedStart || _seeking ||
                               (full && playing && _playerItem.playbackBufferEmpty && !_playerItem.playbackLikelyToKeepUp));
    if (stalled && (_messageKind == JFMessageNone || _messageKind == JFMessageLoading)) {
        [self showMessage:@"Loading…" kind:JFMessageLoading];
    } else if (full && !stalled && _messageKind == JFMessageLoading && _player) {
        [self hideMessage];
    }

    _pauseBadge.hidden = !(_reportedStart && _player && !playing && !_seeking && !_scrubbing && !_upNextStart);

    [self updateEarlyUpNextWithDuration:duration position:position];

    // Overlay: shown on demand, kept while paused or scrubbing, fades while playing.
    if (_overlayVisible) {
        BOOL keep = !playing || _scrubbing || _panel.presented || stalled;
        if (keep) {
            _overlayShownAt = now;
        } else if (-[_overlayShownAt timeIntervalSinceNow] > kOverlayTimeout) {
            [self hideOverlay];
        }
        CGRect track = _barTrack.frame;
        if (isfinite(duration) && duration > 0) {
            double fraction = MAX(0, MIN(1, position / duration));
            if (full && !_scrubbing) {
                double buffered = position;
                CMTime current = _player.currentTime;
                for (NSValue *value in _playerItem.loadedTimeRanges) {
                    CMTimeRange range = value.CMTimeRangeValue;
                    if (CMTimeRangeContainsTime(range, current)) {
                        buffered = CMTimeGetSeconds(CMTimeRangeGetEnd(range));
                    }
                }
                double bufferedFraction = MAX(fraction, MIN(1, buffered / duration));
                _barBuffered.frame = CGRectMake(track.origin.x, track.origin.y,
                                                track.size.width * bufferedFraction, track.size.height);
            }
            _barPlayed.frame = CGRectMake(track.origin.x, track.origin.y, track.size.width * fraction, track.size.height);
            _barKnob.center = CGPointMake(track.origin.x + track.size.width * fraction, CGRectGetMidY(track));
            JFSetText(_remainingLabel, [@"-" stringByAppendingString:JFFormatTime(duration - position)]);
        } else {
            _barBuffered.frame = _barPlayed.frame = CGRectMake(track.origin.x, track.origin.y, 0, track.size.height);
            JFSetText(_remainingLabel, nil);
        }
        _barKnob.hidden = !_scrubbing;
        JFSetText(_elapsedLabel, JFFormatTime(position));
        UIColor *elapsedColor = _scrubbing ? [JFTheme accentColor] : [JFTheme primaryTextColor];
        if (![_elapsedLabel.textColor isEqual:elapsedColor]) _elapsedLabel.textColor = elapsedColor;
    }

    if (full && _reportedStart && (!_lastProgress || -[_lastProgress timeIntervalSinceNow] >= kProgressInterval)) {
        _lastProgress = now;
        [self report:@"progress"];
#ifdef DEBUG
        AVPlayerItemAccessLogEvent *access = _playerItem.accessLog.events.lastObject;
        JFLog(@"player: t=%.0fs rate=%.1f stalls=%ld indicated=%.0fkbps observed=%.0fkbps dropped=%ld",
              self.position, _player.rate, (long)access.numberOfStalls, access.indicatedBitrate / 1000,
              access.observedBitrate / 1000, (long)access.numberOfDroppedVideoFrames);
#endif
    }
}

- (void)showOverlay {
    if (_messageKind == JFMessageError || _upNextStart) return;
    _overlayShownAt = [NSDate date];
    if (!_overlayVisible) {
        _overlayVisible = YES;
        [self updateUI];
        [self placeUpNextCard];
        [UIView animateWithDuration:0.2 animations:^{ self->_overlay.alpha = 1; }];
    }
}

- (void)hideOverlay {
    if (!_overlayVisible && _overlay.alpha == 0) return;
    _overlayVisible = NO;
    [UIView animateWithDuration:0.3 animations:^{
        self->_overlay.alpha = 0;
        [self placeUpNextCard];
    }];
}

// ================================================================ scrubbing

/// Left/Right: move a marker along the bar. A press moves 10 s; holding moves
/// at a speed that grows with how long the arrow has been held, measured in
/// time rather than counted in repeats, which arrive in bunches when the main
/// thread is busy. The seek itself waits until the arrows rest, so a
/// transcoding server is asked to restart once rather than for every step.
- (void)scrubBy:(int)direction {
    double duration = self.duration;
    if (!isfinite(duration) || !_reportedStart) return;
    NSDate *now = [NSDate date];
    if (!_scrubbing) {
        _scrubbing = YES;
        _scrubTarget = _seeking ? _seekTarget : self.position;  // the player still reports the old spot mid-seek
    }
    double delta = 10;
    if (self.handlingRepeat && _scrubHoldStart && _lastScrubInput) {
        double held = [now timeIntervalSinceDate:_scrubHoldStart];
        double dt = MIN(0.5, [now timeIntervalSinceDate:_lastScrubInput]);
        // Video seconds per second held: ~1 min/s at first, ~30 min/s after 5 s.
        double speed = held < 1.5 ? 60 : held < 3 ? 240 : held < 5 ? 720 : 1800;
        delta = speed * dt;
    } else {
        _scrubHoldStart = now;
    }
    _scrubTarget = MAX(0, MIN(duration - 3, _scrubTarget + direction * delta));
    _lastScrubInput = now;
    [self showOverlay];
    [self updateUIFull:NO];
}

- (void)commitScrub {
    _scrubbing = NO;
    _lastScrubInput = nil;
    if (fabs(_scrubTarget - (_seeking ? _seekTarget : self.position)) >= 1) {
        [self seekTo:_scrubTarget];
    }
}

- (void)cancelScrub {
    _scrubbing = NO;
    _lastScrubInput = nil;
    [self updateUI];
}

// ================================================================ Up Next

- (void)fetchNextEpisode {
    NSString *seriesId = [_item[@"SeriesId"] isKindOfClass:[NSString class]] ? _item[@"SeriesId"] : nil;
    if (![_item[@"Type"] isEqual:@"Episode"] || !seriesId) return;
    NSString *itemId = _item[@"Id"];
    __weak JFPlayerScreen *weakSelf = self;
    [[JFAPIClient shared] episodeAfter:itemId series:seriesId completion:^(NSDictionary *episode) {
        JFPlayerScreen *strongSelf = weakSelf;
        if (!strongSelf || ![strongSelf->_item[@"Id"] isEqual:itemId]) return;
        strongSelf->_nextEpisode = episode;
        JFLogDebug(@"player: next episode %@", episode[@"Name"] ?: @"(none)");
    }];
}

- (void)fillUpNextCard {
    JFItem *next = [[JFItem alloc] initWithDictionary:_nextEpisode];
    _upNextTitle.text = next.episodeCode ? [NSString stringWithFormat:@"%@  ·  %@", next.episodeCode, next.name] : next.name;
    _upNextCard.hidden = NO;
    _upNextCard.alpha = 0;
    [self placeUpNextCard];
    [UIView animateWithDuration:0.3 animations:^{ self->_upNextCard.alpha = 1; }];
}

/// The card after an episode: opaque and full size. During the last minute:
/// smaller and see-through, so it covers less of the picture.
- (void)styleUpNextCard:(BOOL)compact {
    _upNextCompact = compact;
    CGFloat k = compact ? 0.78 : 1;  // scale of fonts and spacing
    _upNextCard.backgroundColor = compact ? [UIColor colorWithWhite:0 alpha:0.5] : [JFTheme backgroundColor];
    _upNextCard.layer.cornerRadius = 16 * k;
    CGFloat x = 40 * k, w = 720 * k - 2 * x;
    _upNextHeading.font = [JFTheme fontOfSize:24 * k weight:JFFontWeightMedium];
    _upNextHeading.frame = CGRectMake(x, 30 * k, w, 32 * k);
    _upNextTitle.font = [JFTheme fontOfSize:36 * k weight:JFFontWeightMedium];
    _upNextTitle.frame = CGRectMake(x, 70 * k, w, 48 * k);
    _upNextCountdown.font = [JFTheme fontOfSize:30 * k weight:JFFontWeightRegular];
    _upNextCountdown.frame = CGRectMake(x, 128 * k, w, 40 * k);
    _upNextHint.font = [JFTheme fontOfSize:24 * k weight:JFFontWeightRegular];
    _upNextHint.frame = CGRectMake(x, 182 * k, w, 32 * k);
    [self placeUpNextCard];
}

/// Bottom right; above the info overlay while that is up.
- (void)placeUpNextCard {
    CGRect b = self.view.bounds;
    CGFloat k = _upNextCompact ? 0.78 : 1, width = 720 * k, height = 250 * k;
    CGFloat pad = 96, bottom = b.size.height - pad;
    if (_overlayVisible && _upNextEarly) bottom = _overlay.frame.origin.y - 30;
    _upNextCard.frame = CGRectMake(b.size.width - pad - width, bottom - height, width, height);
}

/// After the episode (setting off): a 10 s countdown on a black screen.
- (void)showUpNext {
    [self hideEarlyUpNext];
    _upNextStart = [NSDate date];
    _upNextHint.text = @"Select: play now   ·   Menu: stop";
    [self styleUpNextCard:NO];
    [self fillUpNextCard];
    [self hideOverlay];
    [self hideMessage];
    [self updateUI];
}

/// During the last minute (setting on): the card counts down to the end of the
/// episode while it keeps playing; the next one starts when it ends.
- (void)updateEarlyUpNextWithDuration:(double)duration position:(double)position {
    BOOL wanted = NO;
    double left = duration - position;
    if ([JFSettings shared].upNextInLastMinute && _nextEpisode && _reportedStart && !_upNextStart &&
        isfinite(duration) && duration > 3 * kUpNextLead) {
        if (left > kUpNextLead) {
            _upNextDismissed = NO;  // scrubbed back: the card may come again
        } else {
            wanted = !_upNextDismissed && !_scrubbing;
        }
    }
    if (wanted && !_upNextEarly) {
        JFLog(@"player: up next card at %@", JFFormatTime(position));
        _upNextEarly = YES;
        _upNextHint.text = @"Select: play now   ·   Menu: hide";
        [self styleUpNextCard:YES];
        [self fillUpNextCard];
    } else if (!wanted && _upNextEarly) {
        [self hideEarlyUpNext];
    }
    if (_upNextEarly) {
        JFSetText(_upNextCountdown, [NSString stringWithFormat:@"Starting in %.0f s", MAX(0, ceil(left))]);
    }
}

- (void)hideEarlyUpNext {
    if (!_upNextEarly) return;
    _upNextEarly = NO;
    _upNextCard.hidden = YES;
    [self placeUpNextCard];
}

- (void)playNextEpisode {
    NSDictionary *next = _nextEpisode;
    _upNextStart = nil;
    [self hideEarlyUpNext];
    _upNextCard.hidden = YES;
    if (!next) {
        [self popScreen];
        return;
    }
    JFLogDebug(@"player: playing next episode %@", next[@"Name"]);
    [self playItem:next];
}

// ================================================================ reporting and teardown

- (NSDictionary *)reportBody {
    return @{
        @"ItemId": _item[@"Id"] ?: @"",
        @"MediaSourceId": _mediaSourceId ?: @"",
        @"PlaySessionId": _playSessionId ?: @"",
        @"PlayMethod": _playMethod ?: @"DirectPlay",
        @"PositionTicks": @((long long)(self.position * JFTicksPerSecond)),
        @"IsPaused": _player.rate == 0 ? @YES : @NO,  // must be a JSON boolean, not 0/1
        @"CanSeek": @YES,
        // Lets the server remember the choice (per series, if the user's settings say so).
        @"AudioStreamIndex": @([_tracks audioIndexFor:_audioIndex]),
        @"SubtitleStreamIndex": @([_tracks subtitleIndexFor:_subtitleIndex]),
    };
}

- (void)report:(NSString *)kind {
    [[JFAPIClient shared] reportPlayback:kind body:[self reportBody]];
}

/// Ends the current stream without leaving the screen: reports it stopped and
/// frees the server's transcode.
- (void)finishCurrentItem {
    if (_reportedStart) {
        [self report:@"stopped"];
    }
    if ([_playMethod isEqualToString:@"Transcode"]) {
        [[JFAPIClient shared] stopTranscodingForPlaySession:_playSessionId];
    }
    _attempt++;  // drops callbacks of the old stream
    [self teardownPlayer];
    _reportedStart = NO;
    _lastProgress = nil;
    _seeking = NO;
    _scrubbing = NO;
}

- (void)stop {
    if (_stopped) {
        return;
    }
    JFLog(@"player: stopping at %@", JFFormatTime(self.position));
    [self finishCurrentItem];
    _stopped = YES;
    [_uiTimer invalidate];  // the timer retains this screen
    _uiTimer = nil;
}

- (void)teardownPlayer {
    [_player pause];
    if (_playerItem) {
        [_playerItem removeObserver:self forKeyPath:@"status" context:kStatusContext];
        [[NSNotificationCenter defaultCenter] removeObserver:self];
    }
    ((AVPlayerLayer *)_videoView.layer).player = nil;
    _player = nil;
    _playerItem = nil;
}

// ================================================================ tracks

- (void)showTrackPanel {
    JFTrackSet *tracks = _tracks;
    if (!tracks || _panel.presented) return;
    _panelAudio = _audioIndex;
    _panelSubtitle = _subtitleIndex;
    _panel = [[JFOptionPanel alloc] initWithTitle:@"Audio & Subtitles"];
    _panel.sections = JFTrackSections(tracks, _audioIndex, _subtitleIndex);
    __weak JFPlayerScreen *weakSelf = self;
    _panel.onSelect = ^(NSInteger section, NSInteger option) {
        JFPlayerScreen *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (section == 0) {
            strongSelf->_panelAudio = [tracks.audio[option] index];
        } else {
            strongSelf->_panelSubtitle = option == 0 ? JFTrackOff : [tracks.subtitles[option - 1] index];
        }
    };
    _panel.onClose = ^{ [weakSelf applyPanelTracks]; };
    [_panel presentInView:self.view];
}

/// After the panel closes: restart the stream at the same spot if the choice changed.
- (void)applyPanelTracks {
    BOOL audioChanged = [_tracks audioIndexFor:_panelAudio] != [_tracks audioIndexFor:_audioIndex];
    BOOL subtitleChanged = [_tracks subtitleIndexFor:_panelSubtitle] != [_tracks subtitleIndexFor:_subtitleIndex];
    if (!audioChanged && !subtitleChanged) return;
    double position = self.position;
    JFLog(@"player: switching tracks at %@", JFFormatTime(position));
    [self finishCurrentItem];
    _audioIndex = _panelAudio;
    _subtitleIndex = _panelSubtitle;
    _startSeconds = position;
    [self requestPlaybackInfo];
}

// ================================================================ remote

- (BOOL)handlesButton:(JFRemoteButton)button {
    return button != JFRemoteButtonMenu;
}

- (BOOL)handleButton:(JFRemoteButton)button {
    if (_panel.presented) {
        return [_panel handleButton:button];
    }
    if (_upNextStart) {
        if (button == JFRemoteButtonSelect || button == JFRemoteButtonPlayPause) {
            [self playNextEpisode];
        }
        return button != JFRemoteButtonMenu;  // Menu: leave
    }
    if (!_player || !_reportedStart) {
        return button != JFRemoteButtonMenu;  // still loading, or an error: only Menu does something
    }
    if (_upNextEarly && !_scrubbing) {
        if (button == JFRemoteButtonSelect) {
            JFLog(@"player: up next, play now");
            [self finishCurrentItem];
            [self playNextEpisode];
            return YES;
        }
        if (button == JFRemoteButtonMenu) {
            _upNextDismissed = YES;
            [self hideEarlyUpNext];
            return YES;
        }
    }
    switch (button) {
        case JFRemoteButtonSelect:
        case JFRemoteButtonPlayPause:
            if (_scrubbing) {
                [self commitScrub];
            } else if (_player.rate > 0) {
                [_player pause];
                [self report:@"progress"];
            } else {
                [_player play];
                [self report:@"progress"];
            }
            [self showOverlay];
            [self updateUIFull:NO];
            return YES;
        case JFRemoteButtonLeft:
        case JFRemoteButtonRight:
            [self scrubBy:button == JFRemoteButtonLeft ? -1 : 1];
            return YES;
        case JFRemoteButtonUp:
            if (_overlayVisible) {
                [self hideOverlay];
            } else {
                [self showOverlay];
            }
            return YES;
        case JFRemoteButtonDown:
            [self showOverlay];
            [self showTrackPanel];
            return YES;
        case JFRemoteButtonMenu:
            if (_scrubbing) {
                [self cancelScrub];
                return YES;
            }
            return NO;  // leave: the screen pops, which stops playback
        default:
            return NO;
    }
}

@end
