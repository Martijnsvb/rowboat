#import "JFAPIClient.h"
#import "JFDebug.h"
#import "JFSettings.h"
#import "JFLog.h"
#import <UIKit/UIKit.h>

NSString *const JFAPIErrorDomain = @"JFAPIErrorDomain";
NSString *const JFSessionExpiredNotification = @"JFSessionExpiredNotification";
const long long JFTicksPerSecond = 10000000LL;

static NSString *const kListFields = @"Overview,PrimaryImageAspectRatio,ProductionYear,ChildCount";
static NSString *const kDetailFields = @"Overview,PrimaryImageAspectRatio,ProductionYear,ChildCount,Genres,Taglines,People";
static NSString *const kImageTypes = @"Primary,Backdrop,Thumb";

static NSString *JFEscape(NSString *value) {
    static NSCharacterSet *allowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        allowed = [NSCharacterSet characterSetWithCharactersInString:
                   @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    });
    return [value stringByAddingPercentEncodingWithAllowedCharacters:allowed];
}

/// Authorization header values must be plain ASCII: Kestrel answers a bare 400
/// to any other byte (the Apple TV's default name contains a no-break space).
/// Jellyfin URL-decodes each value, so percent-encode them like jellyfin-web does.
static NSString *JFHeaderValue(NSString *value) {
    NSArray *words = [value ?: @"" componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    words = [words filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
    return JFEscape([words componentsJoinedByString:@" "]);
}

@implementation JFAPIClient {
    NSURLSession *_session;
    NSURLSession *_slowSession;            // long timeouts, for subtitle extraction
    NSMutableDictionary *_subtitleWaiters; // key -> completion blocks (main queue only)
    NSMutableSet *_preparedSubtitles;
}

+ (instancetype)shared {
    static JFAPIClient *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[JFAPIClient alloc] init]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = 20;
        config.HTTPMaximumConnectionsPerHost = 4;
        config.URLCache = nil;
        _session = [NSURLSession sessionWithConfiguration:config];
        NSURLSessionConfiguration *slow = [NSURLSessionConfiguration defaultSessionConfiguration];
        slow.timeoutIntervalForRequest = 900;   // the server sends nothing until extraction is done
        slow.timeoutIntervalForResource = 1800;
        slow.URLCache = nil;
        _slowSession = [NSURLSession sessionWithConfiguration:slow];
        _subtitleWaiters = [NSMutableDictionary dictionary];
        _preparedSubtitles = [NSMutableSet set];
        _clientName = @"Rowboat";
        NSBundle *bundle = [NSBundle bundleForClass:[JFAPIClient class]];
        _clientVersion = [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0.0.1";
        NSString *name = [UIDevice currentDevice].name;
        _deviceName = name.length ? name : @"Apple TV";
    }
    return self;
}

+ (NSString *)messageForError:(NSError *)error {
    if (!error) return @"Something went wrong.";
    if ([error.domain isEqualToString:NSURLErrorDomain]) {
        switch (error.code) {
            case NSURLErrorNotConnectedToInternet:
            case NSURLErrorNetworkConnectionLost:
                return @"This Apple TV is not connected to the network.";
            case NSURLErrorCannotFindHost:
            case NSURLErrorCannotConnectToHost:
            case NSURLErrorTimedOut:
            case NSURLErrorDNSLookupFailed: {
                NSString *name = [JFSettings shared].serverName ?: @"the server";
                return [NSString stringWithFormat:@"Can't reach %@.\nCheck that it is running and on the same network.", name];
            }
            default:
                return error.localizedDescription ?: @"The connection failed.";
        }
    }
    if ([error.domain isEqualToString:JFAPIErrorDomain]) {
        if (error.code >= 500) return [NSString stringWithFormat:@"The server ran into a problem (HTTP %ld).", (long)error.code];
        if (error.code == 401) return @"The server no longer accepts this sign-in.";
        if (error.code == 404) return @"The server could not find this item.";
    }
    return error.localizedDescription ?: @"Something went wrong.";
}

- (NSString *)authorizationHeader {
    JFSettings *settings = [JFSettings shared];
    NSMutableString *value = [NSMutableString stringWithFormat:
        @"MediaBrowser Client=\"%@\", Device=\"%@\", DeviceId=\"%@\", Version=\"%@\"",
        JFHeaderValue(self.clientName), JFHeaderValue(self.deviceName),
        JFHeaderValue(settings.deviceId), JFHeaderValue(self.clientVersion)];
    if (settings.accessToken.length) {
        [value appendFormat:@", Token=\"%@\"", settings.accessToken];
    }
    return value;
}

- (NSURL *)URLForPath:(NSString *)path query:(NSDictionary *)query {
    NSString *server = [JFSettings shared].serverURL;
    if (!server) {
        return nil;
    }
    NSMutableString *url = [NSMutableString stringWithFormat:@"%@%@", server, path];
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSString *key in [query.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        id value = query[key];
        if ([value isKindOfClass:[NSNumber class]]) {
            value = [value stringValue];
        }
        if ([value length]) {
            [pairs addObject:[NSString stringWithFormat:@"%@=%@", JFEscape(key), JFEscape(value)]];
        }
    }
    if (pairs.count) {
        [url appendFormat:@"%@%@", [path rangeOfString:@"?"].location == NSNotFound ? @"?" : @"&",
                          [pairs componentsJoinedByString:@"&"]];
    }
    return [NSURL URLWithString:url];
}

- (void)send:(NSString *)method path:(NSString *)path query:(NSDictionary *)query body:(id)body
  completion:(JFJSONCompletion)completion {
    // A 401 on a request made with the token means the server ended the session
    // (signed out elsewhere, device removed, token revoked). Sign-in calls are
    // expected to fail that way and don't count.
    BOOL watchSession = [JFSettings shared].accessToken.length && ![path hasPrefix:@"/QuickConnect"] &&
                        ![path hasPrefix:@"/Users/Authenticate"] && ![path isEqualToString:@"/Sessions/Logout"];
    NSURL *url = [self URLForPath:path query:query];
#ifdef DEBUG
    if (JFDebugOffline()) {
        NSError *error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotConnectToHost
                                         userInfo:@{NSLocalizedDescriptionKey: @"Could not connect to the server."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
        return;
    }
#endif
    if (!url) {
        NSError *error = [NSError errorWithDomain:JFAPIErrorDomain code:1
                                         userInfo:@{NSLocalizedDescriptionKey: @"No Jellyfin server is configured."}];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil, error); });
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method;
    [request setValue:[self authorizationHeader] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (body) {
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    } else if (![method isEqualToString:@"GET"]) {
        request.HTTPBody = [NSData data];
    }
    NSURLSessionDataTask *task = [_session dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;
            id json = nil;
            if (data.length) {
                json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            }
            if (!error && (status < 200 || status >= 300)) {
                NSString *text = [[NSString alloc] initWithData:data ?: [NSData data] encoding:NSUTF8StringEncoding];
                error = [NSError errorWithDomain:JFAPIErrorDomain code:status userInfo:@{
                    NSLocalizedDescriptionKey: [NSString stringWithFormat:@"HTTP %ld from %@ %@", (long)status, method, path],
                    @"body": text ?: @""}];
            }
            if (error) {
#ifdef DEBUG
                NSString *auth = [request valueForHTTPHeaderField:@"Authorization"];
                NSString *token = [JFSettings shared].accessToken;
                if (token.length) {
                    auth = [auth stringByReplacingOccurrencesOfString:token withString:@"<token>"];
                }
                NSString *errorBody = error.userInfo[@"body"];
                if (errorBody.length > 300) {
                    errorBody = [errorBody substringToIndex:300];
                }
                JFLog(@"api %@ %@ failed: %@ body=%@ auth=[%@]", method, path, error.localizedDescription,
                      errorBody ?: @"", auth);
#else
                JFLog(@"api %@ failed: %@ %ld", method, error.domain, (long)error.code);
#endif
            }
            if (status == 401 && watchSession) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [[NSNotificationCenter defaultCenter] postNotificationName:JFSessionExpiredNotification object:nil];
                });
            }
            if (completion) {
                dispatch_async(dispatch_get_main_queue(), ^{ completion(error ? nil : json, error); });
            }
        }];
    [task resume];
}

// ---------------------------------------------------------------- server

/// The URLs to try for what the user typed: with http:// if no scheme was given,
/// and with Jellyfin's port 8096 first if no port was given.
static NSArray *JFCandidateURLs(NSString *address) {
    NSString *text = [address stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    while ([text hasSuffix:@"/"]) text = [text substringToIndex:text.length - 1];
    if (!text.length) return @[];
    if ([text rangeOfString:@"://"].location == NSNotFound) text = [@"http://" stringByAppendingString:text];
    NSURLComponents *parts = [NSURLComponents componentsWithString:text];
    if (!parts.host.length) return @[];
    NSMutableArray *urls = [NSMutableArray array];
    if (!parts.port && [parts.scheme.lowercaseString isEqualToString:@"http"] && parts.path.length == 0) {
        NSURLComponents *withPort = [parts copy];
        withPort.port = @8096;
        if (withPort.URL) [urls addObject:withPort.URL.absoluteString];
    }
    if (parts.URL) [urls addObject:parts.URL.absoluteString];
    return urls;
}

- (void)checkServerAddress:(NSString *)address
                completion:(void (^)(NSString *url, NSDictionary *info, NSError *error))completion {
    NSArray *candidates = JFCandidateURLs(address);
    if (!candidates.count) {
        completion(nil, nil, [NSError errorWithDomain:JFAPIErrorDomain code:3
                                             userInfo:@{NSLocalizedDescriptionKey: @"That isn't a valid address."}]);
        return;
    }
    [self checkCandidates:candidates index:0 address:address completion:completion];
}

- (void)checkCandidates:(NSArray *)candidates index:(NSUInteger)index address:(NSString *)address
             completion:(void (^)(NSString *url, NSDictionary *info, NSError *error))completion {
    if (index >= candidates.count) {
        NSString *message = [NSString stringWithFormat:@"No Jellyfin server answered at %@.", address];
        completion(nil, nil, [NSError errorWithDomain:JFAPIErrorDomain code:4
                                             userInfo:@{NSLocalizedDescriptionKey: message}]);
        return;
    }
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = 6;
        config.timeoutIntervalForResource = 8;
        session = [NSURLSession sessionWithConfiguration:config];
    });
    NSString *url = candidates[index];
    NSURL *infoURL = [NSURL URLWithString:[url stringByAppendingString:@"/System/Info/Public"]];
    [[session dataTaskWithURL:infoURL completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSDictionary *info = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        BOOL ok = !error && [info isKindOfClass:[NSDictionary class]] && [info[@"Id"] isKindOfClass:[NSString class]];
        JFLogDebug(@"server check %@: %@", url, ok ? info[@"ServerName"] : (error.localizedDescription ?: @"not Jellyfin"));
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) {
                completion(url, info, nil);
            } else {
                [self checkCandidates:candidates index:index + 1 address:address completion:completion];
            }
        });
    }] resume];
}

- (void)logout {
    [self POST:@"/Sessions/Logout" query:nil body:nil completion:nil];
}

- (void)GET:(NSString *)path query:(NSDictionary *)query completion:(JFJSONCompletion)completion {
    [self send:@"GET" path:path query:query body:nil completion:completion];
}

- (void)POST:(NSString *)path query:(NSDictionary *)query body:(id)body completion:(JFJSONCompletion)completion {
    [self send:@"POST" path:path query:query body:body completion:completion];
}

// ---------------------------------------------------------------- Quick Connect

- (void)quickConnectInitiate:(JFJSONCompletion)completion {
    [self POST:@"/QuickConnect/Initiate" query:nil body:nil completion:completion];
}

- (void)quickConnectState:(NSString *)secret completion:(JFJSONCompletion)completion {
    [self GET:@"/QuickConnect/Connect" query:@{@"secret": secret ?: @""} completion:completion];
}

- (void)authenticateWithQuickConnect:(NSString *)secret completion:(JFJSONCompletion)completion {
    [self POST:@"/Users/AuthenticateWithQuickConnect" query:nil body:@{@"Secret": secret ?: @""}
    completion:^(id json, NSError *error) {
        NSString *token = [json isKindOfClass:[NSDictionary class]] ? json[@"AccessToken"] : nil;
        NSDictionary *user = [json isKindOfClass:[NSDictionary class]] ? json[@"User"] : nil;
        if (!error && [token isKindOfClass:[NSString class]] && [user isKindOfClass:[NSDictionary class]]) {
            JFSettings *settings = [JFSettings shared];
            settings.accessToken = token;
            settings.userId = user[@"Id"];
            settings.userName = user[@"Name"];
            JFLogDebug(@"signed in as %@", settings.userName);
        } else if (!error) {
            error = [NSError errorWithDomain:JFAPIErrorDomain code:2
                                    userInfo:@{NSLocalizedDescriptionKey: @"Unexpected sign-in response."}];
        }
        if (completion) completion(error ? nil : json, error);
    }];
}

// ---------------------------------------------------------------- browsing

- (void)resumeItemsWithLimit:(NSInteger)limit completion:(JFJSONCompletion)completion {
    [self GET:@"/UserItems/Resume" query:@{@"userId": [JFSettings shared].userId ?: @"",
                                          @"limit": @(limit), @"mediaTypes": @"Video",
                                          @"fields": kListFields, @"enableTotalRecordCount": @"false",
                                          @"enableImageTypes": kImageTypes, @"imageTypeLimit": @1}
   completion:completion];
}

- (void)latestVideosWithLimit:(NSInteger)limit completion:(JFJSONCompletion)completion {
    [self GET:@"/Items" query:@{@"userId": [JFSettings shared].userId ?: @"",
                               @"includeItemTypes": @"Movie,Episode,Video", @"recursive": @"true",
                               @"sortBy": @"DateCreated", @"sortOrder": @"Descending",
                               @"limit": @(limit), @"fields": kListFields, @"enableTotalRecordCount": @"false"}
   completion:completion];
}

- (NSString *)userId {
    return [JFSettings shared].userId ?: @"";
}

- (void)userViews:(JFJSONCompletion)completion {
    [self GET:@"/UserViews" query:@{@"userId": self.userId} completion:completion];
}

- (void)nextUpWithLimit:(NSInteger)limit completion:(JFJSONCompletion)completion {
    [self GET:@"/Shows/NextUp" query:@{@"userId": self.userId, @"limit": @(limit), @"fields": kListFields,
                                      @"enableImageTypes": kImageTypes, @"imageTypeLimit": @1,
                                      @"enableTotalRecordCount": @"false", @"enableResumable": @"false"}
   completion:completion];
}

- (void)latestInLibrary:(NSString *)parentId limit:(NSInteger)limit completion:(JFJSONCompletion)completion {
    [self GET:@"/Items/Latest" query:@{@"userId": self.userId, @"parentId": parentId ?: @"", @"limit": @(limit),
                                      @"fields": kListFields, @"enableImageTypes": kImageTypes, @"imageTypeLimit": @1}
   completion:completion];
}

- (void)childrenOf:(NSString *)parentId startIndex:(NSInteger)start limit:(NSInteger)limit
        completion:(JFJSONCompletion)completion {
    [self childrenOf:parentId types:nil startIndex:start limit:limit completion:completion];
}

- (void)childrenOf:(NSString *)parentId types:(NSString *)types startIndex:(NSInteger)start limit:(NSInteger)limit
        completion:(JFJSONCompletion)completion {
    [self childrenOf:parentId types:types extra:nil startIndex:start limit:limit completion:completion];
}

- (void)genresIn:(NSString *)parentId types:(NSString *)types completion:(JFJSONCompletion)completion {
    NSMutableDictionary *query = [@{@"userId": self.userId, @"parentId": parentId ?: @"",
                                    @"sortBy": @"SortName", @"recursive": @"true"} mutableCopy];
    if (types.length) query[@"includeItemTypes"] = types;
    [self GET:@"/Genres" query:query completion:completion];
}

- (void)childrenOf:(NSString *)parentId types:(NSString *)types extra:(NSDictionary *)extra
        startIndex:(NSInteger)start limit:(NSInteger)limit completion:(JFJSONCompletion)completion {
    NSMutableDictionary *query = [@{@"userId": self.userId, @"parentId": parentId ?: @"",
                                    @"sortBy": @"SortName", @"sortOrder": @"Ascending",
                                    @"startIndex": @(start), @"limit": @(limit), @"fields": kListFields,
                                    @"enableImageTypes": kImageTypes, @"imageTypeLimit": @1} mutableCopy];
    if (types.length) {
        // Every item of these types anywhere under the parent, whatever folders hold them.
        query[@"recursive"] = @"true";
        query[@"includeItemTypes"] = types;
    }
    if (extra) [query addEntriesFromDictionary:extra];
    [self GET:@"/Items" query:query completion:completion];
}

- (void)item:(NSString *)itemId completion:(JFJSONCompletion)completion {
    [self GET:[NSString stringWithFormat:@"/Items/%@", itemId] query:@{@"userId": self.userId} completion:completion];
}

- (void)seasonsOfSeries:(NSString *)seriesId completion:(JFJSONCompletion)completion {
    [self GET:[NSString stringWithFormat:@"/Shows/%@/Seasons", seriesId]
        query:@{@"userId": self.userId, @"fields": kListFields, @"enableImageTypes": kImageTypes}
   completion:completion];
}

- (void)episodesOfSeries:(NSString *)seriesId season:(NSString *)seasonId completion:(JFJSONCompletion)completion {
    [self GET:[NSString stringWithFormat:@"/Shows/%@/Episodes", seriesId]
        query:@{@"userId": self.userId, @"seasonId": seasonId ?: @"", @"fields": kListFields,
                @"enableImageTypes": kImageTypes, @"imageTypeLimit": @1}
   completion:completion];
}

- (void)nextUpForSeries:(NSString *)seriesId completion:(JFJSONCompletion)completion {
    [self GET:@"/Shows/NextUp" query:@{@"userId": self.userId, @"seriesId": seriesId, @"limit": @1,
                                      @"fields": kListFields, @"enableResumable": @"true",
                                      @"enableTotalRecordCount": @"false"}
   completion:completion];
}

- (void)episodeAfter:(NSString *)episodeId series:(NSString *)seriesId
          completion:(void (^)(NSDictionary *episode))completion {
    [self GET:[NSString stringWithFormat:@"/Shows/%@/Episodes", seriesId]
        query:@{@"userId": self.userId, @"startItemId": episodeId, @"limit": @2, @"fields": kListFields,
                @"enableImageTypes": kImageTypes, @"imageTypeLimit": @1}
   completion:^(id json, NSError *error) {
        NSArray *items = [json isKindOfClass:[NSDictionary class]] ? json[@"Items"] : nil;
        NSDictionary *next = nil;
        if (items.count >= 2 && [items[0][@"Id"] isEqual:episodeId] && [items[1] isKindOfClass:[NSDictionary class]]) {
            next = items[1];
        }
        if (completion) completion(next);
    }];
}

- (void)setPlayed:(BOOL)played item:(NSString *)itemId completion:(JFJSONCompletion)completion {
    [self send:played ? @"POST" : @"DELETE" path:[NSString stringWithFormat:@"/UserPlayedItems/%@", itemId]
         query:@{@"userId": self.userId} body:nil completion:completion];
}

// ---------------------------------------------------------------- playback

- (void)playbackInfoForItem:(NSString *)itemId profile:(NSDictionary *)profile
             startTimeTicks:(long long)startTicks options:(NSDictionary *)options
                 completion:(JFJSONCompletion)completion {
    JFSettings *settings = [JFSettings shared];
    NSMutableDictionary *body = [@{
        @"UserId": settings.userId ?: @"",
        @"DeviceProfile": profile,
        @"MaxStreamingBitrate": @(settings.maxBitrate),
        @"StartTimeTicks": @(startTicks),
        @"EnableDirectPlay": @YES,
        @"EnableDirectStream": @YES,
        @"EnableTranscoding": @YES,
        @"AllowVideoStreamCopy": @YES,
        @"AllowAudioStreamCopy": @YES,
        @"AutoOpenLiveStream": @YES,
        @"AlwaysBurnInSubtitleWhenTranscoding": @YES,
    } mutableCopy];
    [body addEntriesFromDictionary:options ?: @{}];
    [self POST:[NSString stringWithFormat:@"/Items/%@/PlaybackInfo", itemId]
         query:@{@"userId": settings.userId ?: @""} body:body completion:completion];
}

- (void)prepareSubtitleForItem:(NSString *)itemId mediaSource:(NSString *)mediaSourceId
                         index:(NSInteger)index completion:(void (^)(BOOL ok))completion {
    NSString *key = [NSString stringWithFormat:@"%@/%@/%ld", itemId, mediaSourceId, (long)index];
    if ([_preparedSubtitles containsObject:key]) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(YES); });
        return;
    }
    NSMutableArray *waiters = _subtitleWaiters[key];
    if (waiters) {
        if (completion) [waiters addObject:[completion copy]];
        return;  // already asked
    }
    waiters = [NSMutableArray array];
    if (completion) [waiters addObject:[completion copy]];
    _subtitleWaiters[key] = waiters;
    NSString *path = [NSString stringWithFormat:@"/Videos/%@/%@/Subtitles/%ld/Stream.srt", itemId, mediaSourceId, (long)index];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[self URLForPath:path query:nil]];
    request.timeoutInterval = 900;
    [request setValue:[self authorizationHeader] forHTTPHeaderField:@"Authorization"];
    NSDate *started = [NSDate date];
    JFLogDebug(@"subtitles: preparing %@", path);
    [[_slowSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        BOOL ok = !error && status >= 200 && status < 300;
        JFLog(@"subtitles: %@ after %.0fs (HTTP %ld%@)", ok ? @"ready" : @"failed", -[started timeIntervalSinceNow],
              (long)status, error ? [@", " stringByAppendingString:error.localizedDescription] : @"");
        dispatch_async(dispatch_get_main_queue(), ^{
            NSArray *blocks = self->_subtitleWaiters[key];
            [self->_subtitleWaiters removeObjectForKey:key];
            if (ok) [self->_preparedSubtitles addObject:key];
            for (void (^block)(BOOL) in blocks) block(ok);
        });
    }] resume];
}

- (void)reportPlayback:(NSString *)kind body:(NSDictionary *)body {
    NSString *path = [kind isEqualToString:@"start"] ? @"/Sessions/Playing"
                   : [kind isEqualToString:@"stopped"] ? @"/Sessions/Playing/Stopped"
                   : @"/Sessions/Playing/Progress";
    [self POST:path query:nil body:body completion:nil];
}

- (void)stopTranscodingForPlaySession:(NSString *)playSessionId {
    if (!playSessionId.length) {
        return;
    }
    [self send:@"DELETE" path:@"/Videos/ActiveEncodings"
         query:@{@"deviceId": [JFSettings shared].deviceId ?: @"", @"playSessionId": playSessionId}
          body:nil completion:nil];
}

@end
