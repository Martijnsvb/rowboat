#import "JFImageLoader.h"
#import "JFLog.h"
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>

static const NSUInteger kMemoryLimitBytes = 48 * 1024 * 1024;  // decoded bitmaps; the A5 has 512 MB total
static const unsigned long long kDiskLimitBytes = 150ULL * 1024 * 1024;

@implementation JFImageLoader {
    NSCache *_memory;
    NSURLSession *_session;
    NSMutableDictionary *_pending;  // URL string -> [completion]
    NSString *_diskPath;
    dispatch_queue_t _decodeQueue;
}

+ (instancetype)shared {
    static JFImageLoader *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[JFImageLoader alloc] init]; });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _memory = [[NSCache alloc] init];
        _memory.totalCostLimit = kMemoryLimitBytes;
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.HTTPMaximumConnectionsPerHost = 4;
        config.timeoutIntervalForRequest = 30;
        config.URLCache = nil;
        _session = [NSURLSession sessionWithConfiguration:config];
        _pending = [NSMutableDictionary dictionary];
        NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
                           ?: @"/var/mobile/Library/Caches";
        _diskPath = [caches stringByAppendingPathComponent:@"Rowboat/images"];
        [[NSFileManager defaultManager] createDirectoryAtPath:_diskPath withIntermediateDirectories:YES attributes:nil error:NULL];
        _decodeQueue = dispatch_queue_create("org.rowboat.images", DISPATCH_QUEUE_SERIAL);
        // The Apple TV 3 has one CPU core: keep decoding behind the UI.
        dispatch_set_target_queue(_decodeQueue, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0));
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC),
                       dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{ [self trimDisk]; });
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(memoryWarning)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
    }
    return self;
}

- (void)memoryWarning {
    JFLog(@"images: memory warning, clearing cache");
    [_memory removeAllObjects];
}

- (NSString *)diskFileForURL:(NSURL *)url {
    const char *bytes = url.absoluteString.UTF8String;
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(bytes, (CC_LONG)strlen(bytes), digest);
    NSMutableString *name = [NSMutableString string];
    for (int i = 0; i < CC_MD5_DIGEST_LENGTH; i++) {
        [name appendFormat:@"%02x", digest[i]];
    }
    return [_diskPath stringByAppendingPathComponent:name];
}

static NSString *JFCacheKey(NSURL *url, CGSize size, CGFloat radius) {
    return [NSString stringWithFormat:@"%@#%.0fx%.0f@%.0f", url.absoluteString, size.width, size.height, radius];
}

- (UIImage *)cachedImageForURL:(NSURL *)url size:(CGSize)size cornerRadius:(CGFloat)radius {
    return url ? [_memory objectForKey:JFCacheKey(url, size, radius)] : nil;
}

/// Decodes into a bitmap now, so the main thread never decodes JPEGs. With a
/// size: crops to it (aspect fill) and rounds the corners in the pixels.
static UIImage *JFDecodedImage(NSData *data, CGSize size, CGFloat radius) {
    UIImage *image = [UIImage imageWithData:data];
    if (!image.CGImage) {
        return nil;
    }
    CGFloat srcW = CGImageGetWidth(image.CGImage), srcH = CGImageGetHeight(image.CGImage);
    size_t width = size.width > 0 ? (size_t)size.width : (size_t)srcW;
    size_t height = size.height > 0 ? (size_t)size.height : (size_t)srcH;
    BOOL rounded = radius > 0;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, width, height, 8, 0, space,
        (rounded ? kCGImageAlphaPremultipliedFirst : kCGImageAlphaNoneSkipFirst) | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!ctx) {
        return image;
    }
    CGContextSetInterpolationQuality(ctx, kCGInterpolationMedium);
    CGRect bounds = CGRectMake(0, 0, width, height);
    if (rounded) {
        CGPathRef path = CGPathCreateWithRoundedRect(bounds, radius, radius, NULL);
        CGContextAddPath(ctx, path);
        CGContextClip(ctx);
        CGPathRelease(path);
    }
    CGFloat scale = MAX(width / srcW, height / srcH);  // aspect fill, centred
    CGRect target = CGRectMake((width - srcW * scale) / 2, (height - srcH * scale) / 2, srcW * scale, srcH * scale);
    CGContextDrawImage(ctx, target, image.CGImage);
    CGImageRef decoded = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    UIImage *result = [UIImage imageWithCGImage:decoded];
    CGImageRelease(decoded);
    return result;
}

- (void)finish:(NSString *)key image:(UIImage *)image {
    if (image) {
        NSUInteger cost = (NSUInteger)(image.size.width * image.size.height * 4);
        [_memory setObject:image forKey:key cost:cost];
    }
    NSArray *completions = _pending[key];
    [_pending removeObjectForKey:key];
    for (void (^completion)(UIImage *) in completions) {
        completion(image);
    }
}

- (void)loadURL:(NSURL *)url completion:(void (^)(UIImage *))completion {
    [self loadURL:url size:CGSizeZero cornerRadius:0 completion:completion];
}

- (void)loadURL:(NSURL *)url size:(CGSize)size cornerRadius:(CGFloat)radius completion:(void (^)(UIImage *))completion {
    if (!url) {
        if (completion) completion(nil);
        return;
    }
    NSString *key = JFCacheKey(url, size, radius);
    UIImage *cached = [_memory objectForKey:key];
    if (cached) {
        if (completion) completion(cached);
        return;
    }
    NSMutableArray *waiting = _pending[key];
    if (waiting) {
        if (completion) [waiting addObject:[completion copy]];
        return;
    }
    _pending[key] = completion ? [NSMutableArray arrayWithObject:[completion copy]] : [NSMutableArray array];

    NSString *file = [self diskFileForURL:url];
    dispatch_async(_decodeQueue, ^{
        NSData *data = [NSData dataWithContentsOfFile:file];
        UIImage *image = data ? JFDecodedImage(data, size, radius) : nil;
        if (image) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self finish:key image:image]; });
            return;
        }
        NSURLSessionDataTask *task = [self->_session dataTaskWithURL:url
            completionHandler:^(NSData *body, NSURLResponse *response, NSError *error) {
                NSInteger status = [(NSHTTPURLResponse *)response statusCode];
                if (error || status != 200 || !body.length) {
                    if (status != 404) {
                        JFLogDebug(@"images: %@ failed (%ld %@)", url.path, (long)status, error.localizedDescription ?: @"");
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{ [self finish:key image:nil]; });
                    return;
                }
                dispatch_async(self->_decodeQueue, ^{
                    UIImage *downloaded = JFDecodedImage(body, size, radius);
                    if (downloaded) {
                        [body writeToFile:file atomically:YES];
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{ [self finish:key image:downloaded]; });
                });
            }];
        [task resume];
    });
}

/// Deletes the oldest files once the disk cache is over its limit.
- (void)trimDisk {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *dir = [NSURL fileURLWithPath:_diskPath];
    NSArray *keys = @[NSURLContentModificationDateKey, NSURLFileSizeKey];
    NSArray *files = [fm contentsOfDirectoryAtURL:dir includingPropertiesForKeys:keys options:0 error:NULL];
    unsigned long long total = 0;
    NSMutableArray *entries = [NSMutableArray array];
    for (NSURL *file in files) {
        NSDictionary *values = [file resourceValuesForKeys:keys error:NULL];
        total += [values[NSURLFileSizeKey] unsignedLongLongValue];
        [entries addObject:@[file, values[NSURLContentModificationDateKey] ?: [NSDate distantPast], values[NSURLFileSizeKey] ?: @0]];
    }
    if (total <= kDiskLimitBytes) {
        return;
    }
    [entries sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[1] compare:b[1]]; }];
    for (NSArray *entry in entries) {
        if (total <= kDiskLimitBytes * 3 / 4) {
            break;
        }
        [fm removeItemAtURL:entry[0] error:NULL];
        total -= [entry[2] unsignedLongLongValue];
    }
    JFLog(@"images: trimmed disk cache to %llu MB", total / (1024 * 1024));
}

@end

@implementation UIImageView (JFRemoteImage)

static char kKeyKey;

- (void)jf_setImageURL:(NSURL *)url size:(CGSize)size cornerRadius:(CGFloat)radius shown:(void (^)(void))shown {
    NSString *key = url ? JFCacheKey(url, size, radius) : nil;
    NSString *current = objc_getAssociatedObject(self, &kKeyKey);
    if (key && [key isEqualToString:current]) {
        return;
    }
    objc_setAssociatedObject(self, &kKeyKey, key, OBJC_ASSOCIATION_COPY_NONATOMIC);
    UIImage *cached = [[JFImageLoader shared] cachedImageForURL:url size:size cornerRadius:radius];
    self.image = cached;
    if (cached) {
        if (shown) shown();
        return;
    }
    if (!url) {
        return;
    }
    __weak UIImageView *weakSelf = self;
    [[JFImageLoader shared] loadURL:url size:size cornerRadius:radius completion:^(UIImage *image) {
        UIImageView *view = weakSelf;
        if (!view || ![objc_getAssociatedObject(view, &kKeyKey) isEqualToString:key] || !image) {
            return;
        }
        view.image = image;
        if (shown) shown();
        view.alpha = 0;
        [UIView animateWithDuration:0.2 animations:^{ view.alpha = 1; }];
    }];
}

@end
