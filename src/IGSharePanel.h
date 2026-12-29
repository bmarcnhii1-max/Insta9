#import <UIKit/UIKit.h>
@class IGMedia;
@interface IGSharePanel : UIView
+ (void)showMedia:(IGMedia *)media on:(UIViewController *)owner closed:(void (^)(void))closed;
@end
