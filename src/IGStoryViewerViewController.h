#import <UIKit/UIKit.h>
#import "IGModels.h"

@interface IGStoryViewerViewController : UIViewController
- (instancetype)initWithTrayItem:(IGStoryTrayItem *)trayItem;
- (instancetype)initWithTrayItems:(NSArray *)authors index:(NSInteger)index;
- (instancetype)initWithClips:(NSArray *)clips index:(NSInteger)index nextMaxId:(NSString *)cursor;
@end
