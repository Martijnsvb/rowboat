#import <Foundation/Foundation.h>

/// Jellyfin DeviceProfile for the Apple TV 3 (A1469) under software 8.4.x:
/// H.264 High/Main up to 1080p30 level 4.1, 8-bit SDR; AAC-LC, MP3 and AC-3;
/// MP4/M4V/MOV files, or HTTP Live Streaming with MPEG-TS segments (no fMP4
/// before iOS 10). Everything else is remuxed/transcoded by the server.
/// Subtitles are burned in by the server.
@interface JFDeviceProfile : NSObject
+ (NSDictionary *)profileWithMaxBitrate:(NSInteger)maxBitrate;
@end
