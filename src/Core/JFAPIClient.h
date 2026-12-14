#import <Foundation/Foundation.h>

typedef void (^JFJSONCompletion)(id json, NSError *error);

extern NSString *const JFAPIErrorDomain;
/// Posted on the main queue when the server rejects this device's sign-in
/// (HTTP 401 on a request that carried the access token).
extern NSString *const JFSessionExpiredNotification;
extern const long long JFTicksPerSecond;

/// Jellyfin REST client (server 10.9+ / 12.x routes). Completions run on the main queue.
@interface JFAPIClient : NSObject

+ (instancetype)shared;  // uses JFSettings

@property (nonatomic, copy, readonly) NSString *clientName;
@property (nonatomic, copy, readonly) NSString *clientVersion;
@property (nonatomic, copy, readonly) NSString *deviceName;

/// A short explanation of a failed request for the person in front of the TV.
+ (NSString *)messageForError:(NSError *)error;

/// Value for the `Authorization` header (includes the token when signed in).
- (NSString *)authorizationHeader;
/// Absolute URL for a server path; `query` values are percent-encoded.
- (NSURL *)URLForPath:(NSString *)path query:(NSDictionary *)query;

- (void)GET:(NSString *)path query:(NSDictionary *)query completion:(JFJSONCompletion)completion;
- (void)POST:(NSString *)path query:(NSDictionary *)query body:(id)body completion:(JFJSONCompletion)completion;

// Server
/// Checks that a Jellyfin server answers at `address` (typed by the user: the
/// scheme and the default port 8096 may be missing). Calls back on the main
/// queue with the address that worked and the server's public info
/// ({ServerName, Id, Version...}), or an error.
- (void)checkServerAddress:(NSString *)address
                completion:(void (^)(NSString *url, NSDictionary *info, NSError *error))completion;
/// Ends this device's session on the server (best effort).
- (void)logout;

// Quick Connect
- (void)quickConnectInitiate:(JFJSONCompletion)completion;          // {Code, Secret, ...}
- (void)quickConnectState:(NSString *)secret completion:(JFJSONCompletion)completion;   // {Authenticated}
/// Exchanges an authorized secret for a session and stores it in JFSettings.
- (void)authenticateWithQuickConnect:(NSString *)secret completion:(JFJSONCompletion)completion;

// Browsing
- (void)resumeItemsWithLimit:(NSInteger)limit completion:(JFJSONCompletion)completion;
- (void)latestVideosWithLimit:(NSInteger)limit completion:(JFJSONCompletion)completion;

- (void)userViews:(JFJSONCompletion)completion;                                     // libraries
- (void)nextUpWithLimit:(NSInteger)limit completion:(JFJSONCompletion)completion;
- (void)latestInLibrary:(NSString *)parentId limit:(NSInteger)limit completion:(JFJSONCompletion)completion;  // bare array
- (void)childrenOf:(NSString *)parentId startIndex:(NSInteger)start limit:(NSInteger)limit
     completion:(JFJSONCompletion)completion;                                          // {Items, TotalRecordCount}
/// With `types` (e.g. @"Movie"): all items of those types at any depth under the parent.
- (void)childrenOf:(NSString *)parentId types:(NSString *)types startIndex:(NSInteger)start limit:(NSInteger)limit
        completion:(JFJSONCompletion)completion;
/// As above; `extra` adds to or replaces query parameters (sortBy, sortOrder, filters, genres...).
- (void)childrenOf:(NSString *)parentId types:(NSString *)types extra:(NSDictionary *)extra
        startIndex:(NSInteger)start limit:(NSInteger)limit completion:(JFJSONCompletion)completion;
/// Genres used by the given item types under a library: {Items: [{Name}]}.
- (void)genresIn:(NSString *)parentId types:(NSString *)types completion:(JFJSONCompletion)completion;
- (void)item:(NSString *)itemId completion:(JFJSONCompletion)completion;
- (void)seasonsOfSeries:(NSString *)seriesId completion:(JFJSONCompletion)completion;
- (void)episodesOfSeries:(NSString *)seriesId season:(NSString *)seasonId completion:(JFJSONCompletion)completion;
- (void)nextUpForSeries:(NSString *)seriesId completion:(JFJSONCompletion)completion;
/// The episode after `episodeId` in series order (across seasons), or nil.
- (void)episodeAfter:(NSString *)episodeId series:(NSString *)seriesId
          completion:(void (^)(NSDictionary *episode))completion;
- (void)setPlayed:(BOOL)played item:(NSString *)itemId completion:(JFJSONCompletion)completion;

// Playback
/// `options` go into the request body as is (AudioStreamIndex, SubtitleStreamIndex,
/// MediaSourceId, EnableDirectPlay...), overriding the defaults.
- (void)playbackInfoForItem:(NSString *)itemId profile:(NSDictionary *)profile
             startTimeTicks:(long long)startTicks options:(NSDictionary *)options
                 completion:(JFJSONCompletion)completion;
/// Has the server extract an embedded text subtitle, which it must do before it
/// can burn it in: it reads the whole video file once (minutes for a large file
/// on a NAS), then caches the result. Calls back on the main queue when done.
/// Concurrent calls for the same track share one request.
- (void)prepareSubtitleForItem:(NSString *)itemId mediaSource:(NSString *)mediaSourceId
                         index:(NSInteger)index completion:(void (^)(BOOL ok))completion;
- (void)reportPlayback:(NSString *)kind body:(NSDictionary *)body;  // kind: start | progress | stopped
- (void)stopTranscodingForPlaySession:(NSString *)playSessionId;

@end
