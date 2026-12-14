#import <Foundation/Foundation.h>

/// Persistent app settings and the signed-in session, stored in
/// /var/mobile/Library/Preferences/org.rowboat.plist (AppleTV.app's own
/// NSUserDefaults domain is not ours to use).
@interface JFSettings : NSObject

+ (instancetype)shared;

@property (nonatomic, copy) NSString *serverURL;     // e.g. http://192.168.1.10:8096
@property (nonatomic, copy) NSString *serverName;    // as the server calls itself
@property (nonatomic, copy) NSString *serverId;
@property (nonatomic, copy, readonly) NSString *deviceId;  // generated once
@property (nonatomic, copy) NSString *accessToken;
@property (nonatomic, copy) NSString *userId;
@property (nonatomic, copy) NSString *userName;
@property (nonatomic) NSInteger maxBitrate;          // bits per second
/// Show the Up Next card during an episode's last minute (default YES);
/// NO shows it after the episode ends, with a 10 s countdown.
@property (nonatomic) BOOL upNextInLastMinute;
/// Last known libraries [{Id, Name, CollectionType}], for the main menu.
@property (nonatomic, copy) NSArray *libraries;

/// How a library grid is sorted and filtered, per library id:
/// {sort: index, show: index, genre: name or absent}.
- (NSDictionary *)browseOptionsForLibrary:(NSString *)libraryId;
- (void)setBrowseOptions:(NSDictionary *)options forLibrary:(NSString *)libraryId;

@property (nonatomic, readonly) BOOL isSignedIn;
- (void)signOut;

@end
