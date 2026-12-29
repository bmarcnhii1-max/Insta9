#import "IGImageLoader.h"
#import "IGWarp.h"
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonCrypto.h>

static const NSUInteger IGDiskLimit = 64 * 1024 * 1024;
static const NSUInteger IGFileLimit = 1500;

@interface IGImageLoader ()
@property (nonatomic, strong) NSCache *cache;
@property (nonatomic, strong) NSMutableDictionary *pending; // url -> [blocks]
@property (nonatomic, strong) NSOperationQueue *queue;
@property (nonatomic, strong) NSOperationQueue *avatarQueue;
@property (nonatomic, copy) NSString *diskCachePath;
@property (atomic) NSUInteger generation;
@property (nonatomic) unsigned long long diskBytes;
@property (nonatomic) NSUInteger fileCount;
@property (nonatomic) double downloadedBytes;
@property (nonatomic) double downloadSeconds;
@end

@implementation IGImageLoader {
    dispatch_queue_t _disk;
}

+ (instancetype)sharedLoader {
    static IGImageLoader *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[self alloc] init]; });
    return shared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _cache = [[NSCache alloc] init];
        _cache.countLimit = 120;
        _cache.totalCostLimit = 16 * 1024 * 1024;
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(memoryWarning:) name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
        _pending = [NSMutableDictionary dictionary];
        _queue = [[NSOperationQueue alloc] init];
        _queue.maxConcurrentOperationCount = 2;
        _avatarQueue = [[NSOperationQueue alloc] init];
        _avatarQueue.maxConcurrentOperationCount = 1;
        NSString *caches = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) objectAtIndex:0];
        _diskCachePath = [caches stringByAppendingPathComponent:@"insta9-image-cache"];
        _disk = dispatch_queue_create("insta9.images.disk", DISPATCH_QUEUE_SERIAL);
        dispatch_async(_disk, ^{
            [[NSFileManager defaultManager] createDirectoryAtPath:self.diskCachePath withIntermediateDirectories:YES attributes:nil error:nil];
            [self trimDiskCache];
        });
    }
    return self;
}

- (void)memoryWarning:(NSNotification *)note { [self.cache removeAllObjects]; }
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

+ (UIImage *)thumbnailFromData:(NSData *)data maxPixel:(CGFloat)maxPixel {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) return nil;
    NSDictionary *options = @{
        (__bridge id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (__bridge id)kCGImageSourceThumbnailMaxPixelSize: @(MAX(1.0, maxPixel)),
    };
    CGImageRef thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!thumb) return nil;
    UIImage *image = [UIImage imageWithCGImage:thumb];
    CGImageRelease(thumb);
    return image;
}

- (void)loadImageForURL:(NSString *)url completion:(void (^)(UIImage *image))completion {
    [self loadImageForURL:url maxPixel:1024 completion:completion];
}

- (void)loadImageForURL:(NSString *)url maxPixel:(CGFloat)maxPixel completion:(void (^)(UIImage *image))completion {
    if ([url length] == 0 || !completion) return;
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"IGDataSaver"]) maxPixel = MIN(640, maxPixel);
    NSUInteger generation = self.generation;
    NSString *key = [NSString stringWithFormat:@"%@|%ld|%lu", url, (long)maxPixel, (unsigned long)generation];
    UIImage *cached = [self.cache objectForKey:key];
    if (cached) { completion(cached); return; }

    @synchronized (self.pending) {
        NSMutableArray *blocks = self.pending[key];
        if (blocks) { [blocks addObject:[completion copy]]; return; }
        self.pending[key] = [NSMutableArray arrayWithObject:[completion copy]];
    }

    NSURL *target = IGWarpMediaURL([NSURL URLWithString:url]);
    if (!target) {
        @synchronized (self.pending) { [self.pending removeObjectForKey:key]; }
        completion(nil);
        return;
    }
    NSOperationQueue *downloads = maxPixel <= 128 ? _avatarQueue : _queue;
    [downloads addOperationWithBlock:^{
        NSString *diskPath = [self diskPathForURL:url];
        __block NSData *data;
        dispatch_sync(self->_disk, ^{
            data = [NSData dataWithContentsOfFile:diskPath];
        });
        UIImage *image = data ? [IGImageLoader thumbnailFromData:data maxPixel:maxPixel] : nil;
        if (!image) {
            NSURLRequest *request = [NSURLRequest requestWithURL:target cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:30];
            NSURLResponse *response = nil;
            NSTimeInterval start = [NSProcessInfo processInfo].systemUptime;
            data = [NSURLConnection sendSynchronousRequest:request returningResponse:&response error:nil];
            NSTimeInterval elapsed = [NSProcessInfo processInfo].systemUptime - start;
            BOOL http = [response isKindOfClass:[NSHTTPURLResponse class]];
            if (http && [(NSHTTPURLResponse *)response statusCode] != 200) data = nil;
            if (data.length) image = [IGImageLoader thumbnailFromData:data maxPixel:maxPixel];
            if (image && http && elapsed > 0) {
                @synchronized (self) {
                    _downloadedBytes += data.length;
                    _downloadSeconds += elapsed;
                }
            }
            if (image && data.length <= IGDiskLimit) {
                dispatch_sync(self->_disk, ^{
                    if (generation != self.generation) return;
                    NSDictionary *old = [[NSFileManager defaultManager] attributesOfItemAtPath:diskPath error:nil];
                    if ([data writeToFile:diskPath atomically:YES]) {
                        self.diskBytes += data.length;
                        self.diskBytes -= MIN(self.diskBytes, [old fileSize]);
                        if (!old) self.fileCount++;
                        if (self.diskBytes > IGDiskLimit || self.fileCount > IGFileLimit) [self trimDiskCache];
                    }
                });
            }
        }
        NSArray *blocks = nil;
        @synchronized (self.pending) {
            blocks = [self.pending[key] copy];
            [self.pending removeObjectForKey:key];
            if (image && generation == self.generation) {
                [self.cache setObject:image forKey:key cost:(NSUInteger)(image.size.width * image.size.height * 4)];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            for (void (^block)(UIImage *) in blocks) block(image);
        });
    }];
}

- (NSString *)diskPathForURL:(NSString *)url {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(url.UTF8String, (CC_LONG)strlen(url.UTF8String), hash);
    NSMutableString *name = [NSMutableString stringWithCapacity:64];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [name appendFormat:@"%02x", hash[i]];
    return [self.diskCachePath stringByAppendingPathComponent:name];
}

- (double)downloadSpeed {
    @synchronized (self) {
        return _downloadSeconds > 0 ? _downloadedBytes / _downloadSeconds : 0;
    }
}

// Serial disk queue only. Leave headroom so ordinary writes need no directory scan.
- (void)trimDiskCache {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    _diskBytes = 0;
    for (NSString *name in [fm contentsOfDirectoryAtPath:_diskCachePath error:nil]) {
        @autoreleasepool {
            NSString *path = [_diskCachePath stringByAppendingPathComponent:name];
            NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
            if (!attrs) continue;
            _diskBytes += [attrs fileSize];
            files[path] = @[attrs[NSFileModificationDate] ?: [NSDate distantPast], @([attrs fileSize])];
        }
    }
    _fileCount = files.count;
    if (_diskBytes <= IGDiskLimit && _fileCount <= IGFileLimit) return;
    NSArray *oldest = [files keysSortedByValueUsingComparator:^NSComparisonResult(id a, id b) {
        return [a[0] compare:b[0]];
    }];
    for (NSString *path in oldest) {
        if (_diskBytes <= IGDiskLimit * 3 / 4 && _fileCount <= IGFileLimit * 3 / 4) break;
        if ([fm removeItemAtPath:path error:nil]) {
            _diskBytes -= [files[path][1] unsignedLongLongValue];
            _fileCount--;
        }
    }
}

- (NSUInteger)diskCacheSizeBytes {
    __block NSUInteger bytes;
    dispatch_sync(_disk, ^{ [self trimDiskCache]; bytes = (NSUInteger)self.diskBytes; });
    return bytes;
}

- (void)measureDiskCache:(void (^)(NSUInteger))completion {
    dispatch_async(_disk, ^{
        [self trimDiskCache];
        NSUInteger bytes = (NSUInteger)self.diskBytes;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(bytes); });
    });
}

- (void)clearCaches { [self clearCachesWithCompletion:nil]; }

- (void)clearCachesWithCompletion:(void (^)(void))completion {
    @synchronized (self.pending) {
        self.generation++;
        [self.cache removeAllObjects];
        dispatch_async(_disk, ^{
            NSFileManager *fm = [NSFileManager defaultManager];
            for (NSString *file in [fm contentsOfDirectoryAtPath:self.diskCachePath error:nil]) {
                [fm removeItemAtPath:[self.diskCachePath stringByAppendingPathComponent:file] error:nil];
            }
            [self trimDiskCache];
            if (completion) dispatch_async(dispatch_get_main_queue(), completion);
        });
    }
}

@end
