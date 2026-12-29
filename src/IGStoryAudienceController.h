#import <UIKit/UIKit.h>

@interface IGStoryAudienceController : UIViewController
@property (nonatomic, copy) NSArray *stories;
@property (nonatomic) NSInteger selected;
@property (nonatomic, copy) void (^selectionChanged)(NSInteger);
@end
