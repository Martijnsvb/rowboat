#import "JFSettings.h"
#import "JFLog.h"

static NSString *const kPath = @"/var/mobile/Library/Preferences/org.rowboat.plist";

// Note: no @synchronized / @try in this project. Both need the armv7 SjLj unwinder
// symbols, which the iOS 10.3 SDK stubs do not export (link fails).
@implementation JFSettings {
    NSMutableDictionary *_values;
    NSLock *_lock;
}

+ (instancetype)shared {
    static JFSettings *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[JFSettings alloc] init]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [[NSLock alloc] init];
        _values = [[NSDictionary dictionaryWithContentsOfFile:kPath] mutableCopy] ?: [NSMutableDictionary dictionary];
        if (![_values[@"deviceId"] length]) {
            _values[@"deviceId"] = [[[NSUUID UUID] UUIDString] lowercaseString];
            [self save];
        }
    }
    return self;
}

- (void)save {
    if (![_values writeToFile:kPath atomically:YES]) {
        JFLog(@"settings: could not write %@", kPath);
    }
}

- (id)objectForKey:(NSString *)key {
    [_lock lock];
    id value = _values[key];
    [_lock unlock];
    return value;
}

- (void)setObject:(id)value forKey:(NSString *)key {
    [_lock lock];
    if (value) {
        _values[key] = value;
    } else {
        [_values removeObjectForKey:key];
    }
    [self save];
    [_lock unlock];
}

- (NSString *)serverURL {
    NSString *url = [self objectForKey:@"serverURL"];
    while ([url hasSuffix:@"/"]) {
        url = [url substringToIndex:url.length - 1];
    }
    return url.length ? url : nil;
}

- (void)setServerURL:(NSString *)serverURL { [self setObject:[serverURL copy] forKey:@"serverURL"]; }
- (NSString *)serverName { return [self objectForKey:@"serverName"]; }
- (void)setServerName:(NSString *)name { [self setObject:[name copy] forKey:@"serverName"]; }
- (NSString *)serverId { return [self objectForKey:@"serverId"]; }
- (void)setServerId:(NSString *)serverId { [self setObject:[serverId copy] forKey:@"serverId"]; }
- (NSString *)deviceId { return [self objectForKey:@"deviceId"]; }
- (NSString *)accessToken { return [self objectForKey:@"accessToken"]; }
- (void)setAccessToken:(NSString *)token { [self setObject:[token copy] forKey:@"accessToken"]; }
- (NSString *)userId { return [self objectForKey:@"userId"]; }
- (void)setUserId:(NSString *)userId { [self setObject:[userId copy] forKey:@"userId"]; }
- (NSString *)userName { return [self objectForKey:@"userName"]; }
- (void)setUserName:(NSString *)userName { [self setObject:[userName copy] forKey:@"userName"]; }

- (NSInteger)maxBitrate {
    NSInteger value = [[self objectForKey:@"maxBitrate"] integerValue];
    return value > 0 ? value : 30000000;  // the most the Apple TV 3 handles reliably
}

- (void)setMaxBitrate:(NSInteger)maxBitrate { [self setObject:@(maxBitrate) forKey:@"maxBitrate"]; }

- (BOOL)upNextInLastMinute {
    id value = [self objectForKey:@"upNextInLastMinute"];
    return value ? [value boolValue] : YES;
}

- (void)setUpNextInLastMinute:(BOOL)value { [self setObject:@(value) forKey:@"upNextInLastMinute"]; }

- (NSDictionary *)browseOptionsForLibrary:(NSString *)libraryId {
    NSDictionary *all = [self objectForKey:@"browse"];
    NSDictionary *options = [all isKindOfClass:[NSDictionary class]] && libraryId ? all[libraryId] : nil;
    return [options isKindOfClass:[NSDictionary class]] ? options : @{};
}

- (void)setBrowseOptions:(NSDictionary *)options forLibrary:(NSString *)libraryId {
    if (!libraryId) return;
    NSDictionary *all = [self objectForKey:@"browse"];
    NSMutableDictionary *updated = [all isKindOfClass:[NSDictionary class]] ? [all mutableCopy] : [NSMutableDictionary dictionary];
    updated[libraryId] = options ?: @{};
    [self setObject:updated forKey:@"browse"];
}

- (NSArray *)libraries {
    id value = [self objectForKey:@"libraries"];
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

- (void)setLibraries:(NSArray *)libraries {
    if (![libraries isEqualToArray:self.libraries]) {
        [self setObject:[libraries copy] forKey:@"libraries"];
    }
}

- (BOOL)isSignedIn {
    return self.serverURL && self.accessToken.length && self.userId.length;
}

- (void)signOut {
    [_lock lock];
    [_values removeObjectsForKeys:@[@"accessToken", @"userId", @"userName", @"libraries"]];
    [self save];
    [_lock unlock];
}

@end
