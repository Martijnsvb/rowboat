#import <UIKit/UIKit.h>

/// Downloads, decodes (off the main thread, at low priority) and caches images
/// in memory and on disk (Library/Caches/Rowboat/images). Completions run on
/// the main queue.
///
/// With a size, the image is cropped to that size (aspect fill) and its corners
/// are rounded in the bitmap itself: views then need no clipping or corner
/// masks, each of which costs the A5's GPU an extra render pass every frame.
@interface JFImageLoader : NSObject
+ (instancetype)shared;
- (void)loadURL:(NSURL *)url completion:(void (^)(UIImage *image))completion;
- (void)loadURL:(NSURL *)url size:(CGSize)size cornerRadius:(CGFloat)radius
     completion:(void (^)(UIImage *image))completion;
/// Synchronous memory-cache lookup, so a tile can show a cached image without a flash.
- (UIImage *)cachedImageForURL:(NSURL *)url size:(CGSize)size cornerRadius:(CGFloat)radius;
@end

@interface UIImageView (JFRemoteImage)
/// Loads `url` cropped to `size` with rounded corners. A later call (or nil)
/// cancels the earlier one's effect. `shown` runs whenever the view gets an image.
- (void)jf_setImageURL:(NSURL *)url size:(CGSize)size cornerRadius:(CGFloat)radius shown:(void (^)(void))shown;
@end
