#import <UIKit/UIKit.h>

@interface IGUserListViewController : UIViewController
- (instancetype)initWithUserId:(NSString *)userId followingList:(BOOL)followingList;
@end