#import <Foundation/Foundation.h>

/// Stream index meaning "let the server pick" (its default for this user).
extern const NSInteger JFTrackAuto;
/// Subtitle stream index meaning "no subtitles".
extern const NSInteger JFTrackOff;

/// One audio or subtitle stream of a media source.
@interface JFTrack : NSObject
@property (nonatomic, readonly) NSInteger index;   // MediaStream.Index
@property (nonatomic, copy, readonly) NSString *title;  // "English · Dolby Digital · 5.1"
/// A text subtitle inside the video file (SRT, ASS...). Before it can be burned
/// in, the server extracts it, reading the whole file once (cached afterwards).
@property (nonatomic, readonly) BOOL embeddedText;
@end

/// The audio and subtitle streams of one Jellyfin MediaSource, and the
/// server's default choice for this user.
@interface JFTrackSet : NSObject
/// From a MediaSourceInfo dictionary (PlaybackInfo or item MediaSources).
+ (instancetype)trackSetWithMediaSource:(NSDictionary *)source;
/// From an item's first MediaSource, or nil if the item has none (list results).
+ (instancetype)trackSetWithItem:(NSDictionary *)item;

@property (nonatomic, copy, readonly) NSString *mediaSourceId;
@property (nonatomic, copy, readonly) NSArray *audio;      // JFTrack
@property (nonatomic, copy, readonly) NSArray *subtitles;  // JFTrack
@property (nonatomic, readonly) NSInteger defaultAudioIndex;     // JFTrackAuto if none
@property (nonatomic, readonly) NSInteger defaultSubtitleIndex;  // JFTrackOff if none
/// More than one audio track, or any subtitles.
@property (nonatomic, readonly) BOOL hasChoices;

/// Resolves JFTrackAuto to the default.
- (NSInteger)audioIndexFor:(NSInteger)index;
- (NSInteger)subtitleIndexFor:(NSInteger)index;
- (NSString *)audioTitleFor:(NSInteger)index;
- (NSString *)subtitleTitleFor:(NSInteger)index;  // "Off" for JFTrackOff
/// The subtitle track `index` resolves to, or nil for Off.
- (JFTrack *)subtitleTrackFor:(NSInteger)index;
@end

/// Sections for a JFOptionPanel: 0 = audio tracks, 1 = "Off" + subtitle tracks
/// (option 0 is Off, option n is subtitles[n - 1]).
NSArray *JFTrackSections(JFTrackSet *tracks, NSInteger audioIndex, NSInteger subtitleIndex);
