#import "JFDeviceProfile.h"

static NSDictionary *JFCondition(NSString *condition, NSString *property, NSString *value, BOOL required) {
    return @{@"Condition": condition, @"Property": property, @"Value": value, @"IsRequired": @(required)};
}

@implementation JFDeviceProfile

+ (NSDictionary *)profileWithMaxBitrate:(NSInteger)maxBitrate {
    NSArray *subtitleFormats = @[@"srt", @"subrip", @"ass", @"ssa", @"vtt", @"webvtt", @"pgs", @"pgssub",
                                 @"dvdsub", @"dvbsub", @"mov_text", @"sub", @"smi", @"ttml"];
    NSMutableArray *subtitles = [NSMutableArray array];
    for (NSString *format in subtitleFormats) {
        [subtitles addObject:@{@"Format": format, @"Method": @"Encode"}];
    }
    return @{
        @"Name": @"Apple TV 3 (Rowboat)",
        @"MaxStreamingBitrate": @(maxBitrate),
        @"MaxStaticBitrate": @(maxBitrate),
        @"MusicStreamingTranscodingBitrate": @192000,
        @"DirectPlayProfiles": @[
            @{@"Container": @"mp4,m4v,mov", @"Type": @"Video", @"VideoCodec": @"h264", @"AudioCodec": @"aac,mp3,ac3"},
            @{@"Container": @"mp3", @"Type": @"Audio", @"AudioCodec": @"mp3"},
            @{@"Container": @"m4a,mp4", @"Type": @"Audio", @"AudioCodec": @"aac,alac"},
        ],
        @"TranscodingProfiles": @[
            @{@"Container": @"ts", @"Type": @"Video", @"VideoCodec": @"h264", @"AudioCodec": @"aac,ac3",
              @"Protocol": @"hls", @"Context": @"Streaming", @"MaxAudioChannels": @"6",
              @"MinSegments": @1, @"BreakOnNonKeyFrames": @NO, @"SegmentLength": @6},
            @{@"Container": @"aac", @"Type": @"Audio", @"AudioCodec": @"aac",
              @"Protocol": @"http", @"Context": @"Streaming", @"MaxAudioChannels": @"2"},
        ],
        @"ContainerProfiles": @[],
        @"CodecProfiles": @[
            @{@"Type": @"Video", @"Codec": @"h264", @"Conditions": @[
                JFCondition(@"EqualsAny", @"VideoProfile", @"high|main|baseline|constrained baseline", NO),
                JFCondition(@"LessThanEqual", @"VideoLevel", @"41", NO),
                JFCondition(@"LessThanEqual", @"Width", @"1920", YES),
                JFCondition(@"LessThanEqual", @"Height", @"1080", YES),
                JFCondition(@"LessThanEqual", @"VideoBitDepth", @"8", NO),
                JFCondition(@"LessThanEqual", @"VideoFramerate", @"30", NO),
                JFCondition(@"NotEquals", @"IsInterlaced", @"true", NO),
                JFCondition(@"EqualsAny", @"VideoRangeType", @"SDR", NO),
            ]},
            @{@"Type": @"VideoAudio", @"Codec": @"aac", @"Conditions": @[
                JFCondition(@"LessThanEqual", @"AudioChannels", @"2", NO),
            ]},
        ],
        @"SubtitleProfiles": subtitles,
    };
}

@end
