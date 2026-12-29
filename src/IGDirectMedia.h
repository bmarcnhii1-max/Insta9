#import <UIKit/UIKit.h>

@interface IGDirectMedia : UIViewController
@property (nonatomic, copy) NSString *thread;
@property (nonatomic, copy) void (^finished)(NSError *);
+ (void)sendMovie:(NSURL *)url thread:(NSString *)thread completion:(void (^)(NSError *))done;
@end
