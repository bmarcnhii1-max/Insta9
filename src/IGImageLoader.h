#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// Tiny image pipeline sized for the iPad mini 1 (512 MB RAM):
/// cost-limited memory cache, coalesced requests per URL and size,
/// thumbnails decoded at display size via ImageIO instead of full images.
@interface IGImageLoader : NSObject

+ (instancetype)sharedLoader;

- (void)loadImageForURL:(NSString *)url completion:(void (^)(UIImage *image))completion;
- (void)loadImageForURL:(NSString *)url maxPixel:(CGFloat)maxPixel completion:(void (^)(UIImage *image))completion;

/// Persistent disk cache (original bytes keyed by URL hash).
- (NSUInteger)diskCacheSizeBytes;
- (void)clearCaches;
- (void)clearCachesWithCompletion:(void (^)(void))completion;
- (void)measureDiskCache:(void (^)(NSUInteger bytes))completion;
/// Successful HTTP image bytes per second this session; zero before sampling.
- (double)downloadSpeed;

@end
