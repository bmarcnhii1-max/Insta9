#import <UIKit/UIKit.h>
#import "IGModels.h"

@interface IGCommentsViewController : UIViewController
@property (nonatomic, strong) IGStoryItem *story;
- (instancetype)initWithMedia:(IGMedia *)media;
@end
