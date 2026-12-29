#import <UIKit/UIKit.h>
@interface IGNotesHeader : UIView
@property (nonatomic, copy) void (^filter)(NSString *);
- (void)refresh;
- (void)refreshIfNeeded;
@end
