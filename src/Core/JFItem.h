#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, JFImageShape) {
    JFImageShapePoster,     // 2:3 portrait
    JFImageShapeLandscape,  // 16:9
    JFImageShapeBackdrop,   // full-screen background
};

/// Read-only view of a Jellyfin BaseItemDto (the JSON dictionary stays in `raw`).
@interface JFItem : NSObject

+ (NSArray *)itemsFromJSON:(id)json;  // accepts {Items: [...]} or a bare array
- (instancetype)initWithDictionary:(NSDictionary *)dict;

@property (nonatomic, copy, readonly) NSDictionary *raw;
@property (nonatomic, copy, readonly) NSString *itemId;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *type;            // Movie, Series, Season, Episode, CollectionFolder, BoxSet, Folder, Video...
@property (nonatomic, copy, readonly) NSString *collectionType;  // movies, tvshows, ... (libraries only)
@property (nonatomic, copy, readonly) NSString *overview;
@property (nonatomic, copy, readonly) NSString *seriesName;
@property (nonatomic, copy, readonly) NSString *seriesId;
@property (nonatomic, copy, readonly) NSString *seasonId;
@property (nonatomic, copy, readonly) NSString *officialRating;
@property (nonatomic, readonly) NSInteger indexNumber;        // episode / season number, or NSNotFound
@property (nonatomic, readonly) NSInteger parentIndexNumber;  // season number of an episode, or NSNotFound
@property (nonatomic, readonly) NSInteger productionYear;     // 0 if unknown
@property (nonatomic, readonly) double communityRating;       // 0 if unknown
@property (nonatomic, readonly) long long runTimeTicks;
@property (nonatomic, readonly) long long playbackPositionTicks;
@property (nonatomic, readonly) double playedPercentage;      // 0...100
@property (nonatomic, readonly) BOOL played;
@property (nonatomic, readonly) NSInteger unplayedItemCount;
@property (nonatomic, readonly) NSInteger childCount;

/// Movies, episodes and other videos: things the player can start.
@property (nonatomic, readonly) BOOL isPlayable;
/// Libraries, folders, box sets: things that open a grid of children.
@property (nonatomic, readonly) BOOL isFolder;
/// "S1:E3" for episodes, nil otherwise.
@property (nonatomic, readonly) NSString *episodeCode;
/// Second line under a tile: year, episode code, or item count.
@property (nonatomic, readonly) NSString *subtitle;
/// "2014 · 2 h 49 min · PG-13 · ★ 8.7"
@property (nonatomic, readonly) NSString *detailLine;

/// Best image of the given shape (falls back across item, parent and series images), or nil.
- (NSURL *)imageURLForShape:(JFImageShape)shape width:(CGFloat)width height:(CGFloat)height;

@end

NSString *JFFormatDuration(long long ticks);  // "1 h 32 min" / "47 min"
