#import <Foundation/Foundation.h>

/// Finds Jellyfin servers on the local network: it broadcasts Jellyfin's
/// discovery message on UDP port 7359 and collects the replies.
@interface JFServerDiscovery : NSObject
/// Calls back on the main queue after `timeout` with
/// @[@{@"Name": ..., @"Address": @"http://host:8096", @"Id": ...}], one per server.
+ (void)discoverWithTimeout:(NSTimeInterval)timeout completion:(void (^)(NSArray *servers))completion;
@end
