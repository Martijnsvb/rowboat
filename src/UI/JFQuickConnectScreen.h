#import "JFScreen.h"

/// Shows a Quick Connect code, waits for the user to approve it in Jellyfin
/// (Profile > Quick Connect), then stores the session in JFSettings.
@interface JFQuickConnectScreen : JFScreen
/// Called on the main queue after a successful sign-in, instead of popping.
@property (nonatomic, copy) void (^onSignedIn)(JFQuickConnectScreen *screen);
/// Replaces the heading, e.g. to say why sign-in is needed again.
@property (nonatomic, copy) NSString *notice;
@end
