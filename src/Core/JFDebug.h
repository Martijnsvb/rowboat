#import <Foundation/Foundation.h>

/// Debug builds only: release builds have none of this, so wrap calls in #ifdef DEBUG.
/// Development aid, driven from SSH through request files in /var/mobile/Library/Logs
/// (tools/snap.sh and tools/atv.sh wrap these):
///   jf-snap.request          render the window to jf-snap.png (video layers render black)
///   jf-open.request <id>     push the screen for a category identifier (e.g. "hello")
///   jf-key.request <names>   press remote buttons: menu up down left right select, space separated
///   jf-open.request offline  make every API request fail as if the server were down
///   jf-open.request online   back to normal
#ifdef DEBUG
void JFDebugStartSnapshotWatcher(void);
/// YES while "offline" is on.
BOOL JFDebugOffline(void);
#endif
