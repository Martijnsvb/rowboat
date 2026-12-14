#import "JFTracks.h"

const NSInteger JFTrackAuto = -2;
const NSInteger JFTrackOff = -1;

@interface JFTrack ()
@property (nonatomic, readwrite) NSInteger index;
@property (nonatomic, copy, readwrite) NSString *title;
@property (nonatomic, readwrite) BOOL embeddedText;
@end

@implementation JFTrack
@end

static NSString *JFStr(id value) {
    return [value isKindOfClass:[NSString class]] && [value length] ? value : nil;
}

/// "eng" -> "English" (ISO 639-2 codes, as Jellyfin stores them).
static NSString *JFLanguageName(NSString *code) {
    if (!code.length || [code isEqualToString:@"und"]) return nil;
    static NSLocale *english;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ english = [[NSLocale alloc] initWithLocaleIdentifier:@"en"]; });
    NSString *canonical = [NSLocale canonicalLanguageIdentifierFromString:code];
    NSString *name = [english displayNameForKey:NSLocaleIdentifier value:canonical ?: code];
    return name.length ? name : code.uppercaseString;
}

static NSString *JFCodecName(NSDictionary *stream) {
    NSString *codec = [JFStr(stream[@"Codec"]) lowercaseString] ?: @"";
    NSString *profile = JFStr(stream[@"Profile"]);
    if ([codec isEqualToString:@"dts"]) return profile ?: @"DTS";
    NSDictionary *names = @{@"aac": @"AAC", @"ac3": @"Dolby Digital", @"eac3": @"Dolby Digital+",
                            @"truehd": @"Dolby TrueHD", @"mp3": @"MP3", @"flac": @"FLAC", @"opus": @"Opus",
                            @"vorbis": @"Vorbis", @"alac": @"ALAC"};
    return names[codec] ?: (codec.length ? codec.uppercaseString : nil);
}

static NSString *JFChannelName(NSDictionary *stream) {
    NSString *layout = JFStr(stream[@"ChannelLayout"]);
    if (layout) {
        NSString *trimmed = [layout componentsSeparatedByString:@"("].firstObject;
        if ([trimmed isEqualToString:@"stereo"]) return @"Stereo";
        if ([trimmed isEqualToString:@"mono"]) return @"Mono";
        return trimmed;
    }
    NSInteger channels = [stream[@"Channels"] integerValue];
    return channels == 2 ? @"Stereo" : channels == 1 ? @"Mono" : channels > 2 ? [NSString stringWithFormat:@"%ld ch", (long)channels] : nil;
}

/// A readable name built from the stream's fields rather than Jellyfin's
/// DisplayTitle, which can carry release file names and the server's own language.
///   audio:     "English · Commentary with Michael Emerson · AAC · Stereo"
///   subtitles: "French · Forced", "Spanish (Latin America)", "English · SDH"
static NSString *JFTrackTitle(NSDictionary *stream, BOOL subtitle) {
    NSString *language = JFLanguageName(JFStr(stream[@"Language"]));
    NSString *title = JFStr(stream[@"Title"]);
    BOOL forced = [stream[@"IsForced"] boolValue];
    BOOL hearingImpaired = [stream[@"IsHearingImpaired"] boolValue];
    NSString *name = language;
    NSString *extra = nil;
    if (title) {
        BOOL releaseName = [title rangeOfString:@" "].location == NSNotFound &&
                           [title componentsSeparatedByString:@"."].count > 3;
        if (!releaseName) {
            // Drop format tags: "French-FORCED-PGS" -> "French" (+ forced).
            NSSet *tags = [NSSet setWithArray:@[@"srt", @"pgs", @"pgssub", @"ass", @"ssa", @"vtt", @"sub", @"subrip",
                                                @"forced", @"sdh", @"cc", @"default", @"full"]];
            NSMutableArray *words = [NSMutableArray array];
            NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@"-_"];
            for (NSString *raw in [title componentsSeparatedByCharactersInSet:separators]) {
                NSString *word = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
                NSString *lower = word.lowercaseString;
                if ([lower isEqualToString:@"forced"]) forced = YES;
                if ([lower isEqualToString:@"sdh"] || [lower isEqualToString:@"cc"]) hearingImpaired = YES;
                if (word.length && ![tags containsObject:lower]) [words addObject:word];
            }
            NSString *clean = [words componentsJoinedByString:@" "];
            if (clean.length) {
                if (!language || [clean rangeOfString:language options:NSCaseInsensitiveSearch].location != NSNotFound ||
                    [language rangeOfString:clean options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    name = clean;  // "Spanish (Latin America)"; "Norwegian" for "Norwegian Bokmål"
                } else {
                    extra = clean;  // "Commentary with Michael Emerson"
                }
            }
        }
    }
    NSMutableArray *parts = [NSMutableArray arrayWithObject:name ?: @"Unknown"];
    if (extra) [parts addObject:extra];
    if (subtitle) {
        if (forced) [parts addObject:@"Forced"];
        if (hearingImpaired) [parts addObject:@"SDH"];
        if ([stream[@"IsExternal"] boolValue]) [parts addObject:@"External"];
    } else {
        NSString *codec = JFCodecName(stream), *channels = JFChannelName(stream);
        if (codec) [parts addObject:codec];
        if (channels) [parts addObject:channels];
    }
    return [parts componentsJoinedByString:@" · "];
}

@implementation JFTrackSet

+ (instancetype)trackSetWithItem:(NSDictionary *)item {
    NSArray *sources = [item[@"MediaSources"] isKindOfClass:[NSArray class]] ? item[@"MediaSources"] : nil;
    NSDictionary *source = sources.firstObject;
    return [source isKindOfClass:[NSDictionary class]] ? [self trackSetWithMediaSource:source] : nil;
}

+ (instancetype)trackSetWithMediaSource:(NSDictionary *)source {
    JFTrackSet *set = [[JFTrackSet alloc] init];
    set->_mediaSourceId = [source[@"Id"] isKindOfClass:[NSString class]] ? source[@"Id"] : nil;
    NSMutableArray *audio = [NSMutableArray array];
    NSMutableArray *subtitles = [NSMutableArray array];
    NSArray *streams = [source[@"MediaStreams"] isKindOfClass:[NSArray class]] ? source[@"MediaStreams"] : @[];
    for (NSDictionary *stream in streams) {
        if (![stream isKindOfClass:[NSDictionary class]]) continue;
        NSString *type = stream[@"Type"];
        BOOL isAudio = [type isEqual:@"Audio"], isSubtitle = [type isEqual:@"Subtitle"];
        if (!isAudio && !isSubtitle) continue;
        JFTrack *track = [[JFTrack alloc] init];
        track.index = [stream[@"Index"] integerValue];
        track.title = JFTrackTitle(stream, isSubtitle);
        if (isSubtitle && ![stream[@"IsExternal"] boolValue]) {
            id text = stream[@"IsTextSubtitleStream"];
            NSSet *textCodecs = [NSSet setWithArray:@[@"subrip", @"srt", @"ass", @"ssa", @"webvtt", @"vtt", @"mov_text", @"text"]];
            track.embeddedText = [text isKindOfClass:[NSNumber class]] ? [text boolValue]
                               : [textCodecs containsObject:[JFStr(stream[@"Codec"]) lowercaseString] ?: @""];
        }
        [(isAudio ? audio : subtitles) addObject:track];
    }
    // Same-named subtitles (an SRT and a PGS English track): tell them apart by format.
    NSCountedSet *names = [[NSCountedSet alloc] initWithArray:[subtitles valueForKey:@"title"]];
    NSDictionary *formats = @{@"subrip": @"Text", @"srt": @"Text", @"ass": @"Styled text", @"ssa": @"Styled text",
                              @"webvtt": @"Text", @"vtt": @"Text", @"mov_text": @"Text", @"pgssub": @"Image",
                              @"pgs": @"Image", @"dvdsub": @"Image", @"dvbsub": @"Image"};
    for (JFTrack *track in subtitles) {
        if ([names countForObject:track.title] < 2) continue;
        for (NSDictionary *stream in streams) {
            if (![stream isKindOfClass:[NSDictionary class]] || [stream[@"Index"] integerValue] != track.index) continue;
            NSString *codec = [JFStr(stream[@"Codec"]) lowercaseString];
            NSString *format = formats[codec] ?: codec.uppercaseString;
            if (format.length) track.title = [track.title stringByAppendingFormat:@" · %@", format];
        }
    }
    set->_audio = audio;
    set->_subtitles = subtitles;
    id defaultAudio = source[@"DefaultAudioStreamIndex"];
    id defaultSubtitle = source[@"DefaultSubtitleStreamIndex"];
    set->_defaultAudioIndex = [defaultAudio isKindOfClass:[NSNumber class]] ? [defaultAudio integerValue]
                            : audio.count ? [audio[0] index] : JFTrackAuto;
    set->_defaultSubtitleIndex = [defaultSubtitle isKindOfClass:[NSNumber class]] ? [defaultSubtitle integerValue] : JFTrackOff;
    return set;
}

- (BOOL)hasChoices {
    return _audio.count > 1 || _subtitles.count > 0;
}

- (NSInteger)audioIndexFor:(NSInteger)index {
    return index == JFTrackAuto ? _defaultAudioIndex : index;
}

- (NSInteger)subtitleIndexFor:(NSInteger)index {
    return index == JFTrackAuto ? _defaultSubtitleIndex : index;
}

static NSString *JFTitleIn(NSArray *tracks, NSInteger index) {
    for (JFTrack *track in tracks) {
        if (track.index == index) return track.title;
    }
    return nil;
}

- (NSString *)audioTitleFor:(NSInteger)index {
    return JFTitleIn(_audio, [self audioIndexFor:index]) ?: @"None";
}

- (JFTrack *)subtitleTrackFor:(NSInteger)index {
    NSInteger resolved = [self subtitleIndexFor:index];
    for (JFTrack *track in _subtitles) {
        if (track.index == resolved) return track;
    }
    return nil;
}

- (NSString *)subtitleTitleFor:(NSInteger)index {
    NSInteger resolved = [self subtitleIndexFor:index];
    return resolved == JFTrackOff ? @"Off" : (JFTitleIn(_subtitles, resolved) ?: @"Off");
}

@end

NSArray *JFTrackSections(JFTrackSet *tracks, NSInteger audioIndex, NSInteger subtitleIndex) {
    NSInteger audio = [tracks audioIndexFor:audioIndex];
    NSInteger subtitle = [tracks subtitleIndexFor:subtitleIndex];
    NSMutableArray *audioTitles = [NSMutableArray array];
    NSInteger audioSelected = -1;
    for (JFTrack *track in tracks.audio) {
        if (track.index == audio) audioSelected = audioTitles.count;
        [audioTitles addObject:track.title];
    }
    NSMutableArray *subtitleTitles = [NSMutableArray arrayWithObject:@"Off"];
    NSInteger subtitleSelected = 0;
    for (JFTrack *track in tracks.subtitles) {
        if (track.index == subtitle) subtitleSelected = subtitleTitles.count;
        [subtitleTitles addObject:track.title];
    }
    return @[@{@"title": @"Audio", @"options": audioTitles, @"selected": @(audioSelected)},
             @{@"title": @"Subtitles", @"options": subtitleTitles, @"selected": @(subtitleSelected)}];
}
