#import "JFItem.h"
#import "JFAPIClient.h"

static NSString *JFString(id value) {
    return [value isKindOfClass:[NSString class]] && [value length] ? value : nil;
}

static NSInteger JFInteger(id value, NSInteger fallback) {
    return [value isKindOfClass:[NSNumber class]] ? [value integerValue] : fallback;
}

static NSDictionary *JFDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

NSString *JFFormatDuration(long long ticks) {
    long minutes = (long)((ticks / JFTicksPerSecond + 30) / 60);
    if (minutes <= 0) {
        return nil;
    }
    return minutes >= 60 ? [NSString stringWithFormat:@"%ld h %ld min", minutes / 60, minutes % 60]
                         : [NSString stringWithFormat:@"%ld min", minutes];
}

@implementation JFItem

+ (NSArray *)itemsFromJSON:(id)json {
    NSArray *list = [json isKindOfClass:[NSArray class]] ? json : JFDict(json)[@"Items"];
    NSMutableArray *items = [NSMutableArray array];
    if ([list isKindOfClass:[NSArray class]]) {
        for (NSDictionary *dict in list) {
            if ([dict isKindOfClass:[NSDictionary class]] && JFString(dict[@"Id"])) {
                [items addObject:[[JFItem alloc] initWithDictionary:dict]];
            }
        }
    }
    return items;
}

- (instancetype)initWithDictionary:(NSDictionary *)dict {
    if ((self = [super init])) {
        _raw = [dict copy];
        _itemId = JFString(dict[@"Id"]);
        _name = JFString(dict[@"Name"]) ?: @"";
        _type = JFString(dict[@"Type"]) ?: @"";
        _collectionType = JFString(dict[@"CollectionType"]);
        _overview = JFString(dict[@"Overview"]);
        _seriesName = JFString(dict[@"SeriesName"]);
        _seriesId = JFString(dict[@"SeriesId"]);
        _seasonId = JFString(dict[@"SeasonId"]);
        _officialRating = JFString(dict[@"OfficialRating"]);
        _indexNumber = JFInteger(dict[@"IndexNumber"], NSNotFound);
        _parentIndexNumber = JFInteger(dict[@"ParentIndexNumber"], NSNotFound);
        _productionYear = JFInteger(dict[@"ProductionYear"], 0);
        _communityRating = [dict[@"CommunityRating"] isKindOfClass:[NSNumber class]] ? [dict[@"CommunityRating"] doubleValue] : 0;
        _runTimeTicks = [dict[@"RunTimeTicks"] isKindOfClass:[NSNumber class]] ? [dict[@"RunTimeTicks"] longLongValue] : 0;
        _childCount = JFInteger(dict[@"ChildCount"], 0);
        NSDictionary *userData = JFDict(dict[@"UserData"]);
        _playbackPositionTicks = [userData[@"PlaybackPositionTicks"] longLongValue];
        _playedPercentage = [userData[@"PlayedPercentage"] doubleValue];
        _played = [userData[@"Played"] boolValue];
        _unplayedItemCount = JFInteger(userData[@"UnplayedItemCount"], 0);
    }
    return self;
}

- (BOOL)isPlayable {
    static NSSet *types;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        types = [NSSet setWithArray:@[@"Movie", @"Episode", @"Video", @"MusicVideo", @"Trailer"]];
    });
    return [types containsObject:_type];
}

- (BOOL)isFolder {
    static NSSet *types;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        types = [NSSet setWithArray:@[@"CollectionFolder", @"UserView", @"Folder", @"BoxSet", @"Playlist"]];
    });
    return [types containsObject:_type] || ([_raw[@"IsFolder"] boolValue] &&
           ![_type isEqualToString:@"Series"] && ![_type isEqualToString:@"Season"]);
}

- (NSString *)episodeCode {
    if (![_type isEqualToString:@"Episode"] || _indexNumber == NSNotFound) {
        return nil;
    }
    if (_parentIndexNumber == NSNotFound) {
        return [NSString stringWithFormat:@"E%ld", (long)_indexNumber];
    }
    return [NSString stringWithFormat:@"S%ld:E%ld", (long)_parentIndexNumber, (long)_indexNumber];
}

- (NSString *)subtitle {
    if ([_type isEqualToString:@"Episode"]) {
        NSString *code = self.episodeCode;
        return code ? [NSString stringWithFormat:@"%@ · %@", code, _name] : _name;
    }
    if ([_type isEqualToString:@"Series"] && _unplayedItemCount > 0) {
        return [NSString stringWithFormat:@"%ld unwatched", (long)_unplayedItemCount];
    }
    if ([_type isEqualToString:@"Season"] && _unplayedItemCount > 0) {
        return [NSString stringWithFormat:@"%ld unwatched", (long)_unplayedItemCount];
    }
    return _productionYear > 0 ? [NSString stringWithFormat:@"%ld", (long)_productionYear] : nil;
}

- (NSString *)detailLine {
    NSMutableArray *parts = [NSMutableArray array];
    if (self.episodeCode) [parts addObject:self.episodeCode];
    if (_productionYear > 0) [parts addObject:[NSString stringWithFormat:@"%ld", (long)_productionYear]];
    NSString *duration = JFFormatDuration(_runTimeTicks);
    if (duration && self.isPlayable) [parts addObject:duration];
    if (_officialRating) [parts addObject:_officialRating];
    if (_communityRating > 0) [parts addObject:[NSString stringWithFormat:@"★ %.1f", _communityRating]];
    return [parts componentsJoinedByString:@"  ·  "];
}

// ------------------------------------------------------------------ images

- (NSURL *)imageURLForItem:(NSString *)itemId type:(NSString *)type tag:(NSString *)tag
                     width:(CGFloat)width height:(CGFloat)height {
    if (!itemId || !tag) {
        return nil;
    }
    // format=Jpg: iOS 8 cannot decode the WebP Jellyfin may otherwise choose.
    return [[JFAPIClient shared] URLForPath:[NSString stringWithFormat:@"/Items/%@/Images/%@", itemId, type]
                                      query:@{@"fillWidth": @((NSInteger)width), @"fillHeight": @((NSInteger)height),
                                              @"quality": @80, @"tag": tag, @"format": @"Jpg"}];
}

- (NSURL *)imageURLForShape:(JFImageShape)shape width:(CGFloat)width height:(CGFloat)height {
    NSDictionary *tags = JFDict(_raw[@"ImageTags"]);
    NSArray *backdrops = [_raw[@"BackdropImageTags"] isKindOfClass:[NSArray class]] ? _raw[@"BackdropImageTags"] : nil;
    NSArray *parentBackdrops = [_raw[@"ParentBackdropImageTags"] isKindOfClass:[NSArray class]] ? _raw[@"ParentBackdropImageTags"] : nil;
    NSURL *url = nil;
#define TRY(ID, TYPE, TAG) if (!url) url = [self imageURLForItem:(ID) type:(TYPE) tag:(TAG) width:width height:height]
    switch (shape) {
        case JFImageShapePoster:
            if ([_type isEqualToString:@"Episode"]) {
                TRY(_seriesId, @"Primary", JFString(_raw[@"SeriesPrimaryImageTag"]));
            }
            TRY(_itemId, @"Primary", JFString(tags[@"Primary"]));
            TRY(_seriesId, @"Primary", JFString(_raw[@"SeriesPrimaryImageTag"]));
            break;
        case JFImageShapeLandscape:
            if ([_type isEqualToString:@"Episode"]) {
                TRY(_itemId, @"Primary", JFString(tags[@"Primary"]));  // episode stills are 16:9
            }
            TRY(_itemId, @"Thumb", JFString(tags[@"Thumb"]));
            TRY(JFString(_raw[@"ParentThumbItemId"]), @"Thumb", JFString(_raw[@"ParentThumbImageTag"]));
            TRY(_itemId, @"Backdrop", JFString(backdrops.firstObject));
            TRY(JFString(_raw[@"ParentBackdropItemId"]), @"Backdrop", JFString(parentBackdrops.firstObject));
            if (self.isFolder) {
                TRY(_itemId, @"Primary", JFString(tags[@"Primary"]));  // library tiles are 16:9
            }
            break;
        case JFImageShapeBackdrop:
            TRY(_itemId, @"Backdrop", JFString(backdrops.firstObject));
            TRY(JFString(_raw[@"ParentBackdropItemId"]), @"Backdrop", JFString(parentBackdrops.firstObject));
            TRY(_seriesId, @"Backdrop", JFString(parentBackdrops.firstObject));
            break;
    }
#undef TRY
    return url;
}

@end
