#import <Foundation/Foundation.h>

/// Appends a line to /var/mobile/Library/Logs/Rowboat.log (and NSLog).
/// Read it with: ssh root@<apple-tv> tail -f /var/mobile/Library/Logs/Rowboat.log
void JFLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

/// Lines with personal details (titles, names, addresses, codes, server replies) or
/// step-by-step detail: logged in debug builds only, compiled out of release builds.
/// Release builds keep JFLog lines, which must carry none of those details.
#ifdef DEBUG
#define JFLogDebug(...) JFLog(__VA_ARGS__)
#else
#define JFLogDebug(...) do { } while (0)
#endif
