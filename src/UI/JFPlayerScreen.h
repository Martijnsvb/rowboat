#import "JFScreen.h"

/// Plays one Jellyfin item with AVPlayer and reports progress to the server.
/// With a nil item it plays the first "Continue Watching" item, else the newest video.
@interface JFPlayerScreen : JFScreen
/// Resumes from the item's saved position.
- (instancetype)initWithItem:(NSDictionary *)item;
/// Starts at `startSeconds` (0 = from the beginning).
- (instancetype)initWithItem:(NSDictionary *)item startSeconds:(double)startSeconds;
/// With chosen streams: JFTrackAuto for the server's default, JFTrackOff for no subtitles.
- (instancetype)initWithItem:(NSDictionary *)item startSeconds:(double)startSeconds
                  audioIndex:(NSInteger)audioIndex subtitleIndex:(NSInteger)subtitleIndex;
@end
