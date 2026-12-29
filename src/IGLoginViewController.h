#import <UIKit/UIKit.h>
@interface IGLoginViewController : UIViewController
- (void)beginSessionImport;
- (void)finishSessionImport:(NSError *)error;
@end
