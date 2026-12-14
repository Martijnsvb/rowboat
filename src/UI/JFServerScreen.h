#import "JFScreen.h"

/// Choose the Jellyfin server: the servers found on the network, or an address
/// typed with the on-screen keyboard. A different server than before signs out.
@interface JFServerScreen : JFScreen
/// Called once a server was checked and saved, with this screen on top.
/// Default: pop back.
@property (nonatomic, copy) void (^onChosen)(JFServerScreen *screen);
@end
