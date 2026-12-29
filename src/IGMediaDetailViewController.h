#import <UIKit/UIKit.h>
#import "IGModels.h"

/// Full-photo view for one media: image, author header, likes, caption.
@interface IGMediaDetailViewController : UIViewController
@property (nonatomic) NSUInteger initialSlide;
- (instancetype)initWithMedia:(IGMedia *)media;
@end

@interface IGRepostPanel : UIView
+ (void)show:(IGMedia *)media inView:(UIView *)view closed:(void (^)(void))closed;
@end
