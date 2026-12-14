#import "JFLog.h"

static NSString *const kLogDir = @"/var/mobile/Library/Logs";
static NSString *const kLogFile = @"/var/mobile/Library/Logs/Rowboat.log";
static const unsigned long long kMaxLogBytes = 1024 * 1024;

void JFLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[Rowboat] %@", message);

    static dispatch_queue_t queue;
    static NSDateFormatter *stamp;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("rowboat.log", DISPATCH_QUEUE_SERIAL);
        stamp = [[NSDateFormatter alloc] init];
        stamp.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    });
    NSDate *now = [NSDate date];
    dispatch_async(queue, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:kLogDir withIntermediateDirectories:YES attributes:nil error:NULL];
        NSDictionary *attrs = [fm attributesOfItemAtPath:kLogFile error:NULL];
        if (!attrs || [attrs fileSize] > kMaxLogBytes) {
            [[NSData data] writeToFile:kLogFile atomically:NO];
        }
        NSString *line = [NSString stringWithFormat:@"%@ %@\n", [stamp stringFromDate:now], message];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:kLogFile];
        [fh seekToEndOfFile];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    });
}
