#import <UIKit/UIKit.h>

@interface IGDirectListViewController : UIViewController
@end

@interface IGDirectThreadViewController : UIViewController
- (instancetype)initWithThreadId:(NSString *)threadId title:(NSString *)title participants:(NSArray *)participants;
@end
