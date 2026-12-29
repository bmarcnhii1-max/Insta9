#import <UIKit/UIKit.h>
#import "IGDirectAttachment.h"

@interface IGAttachmentViewer : UIViewController
- (instancetype)initWithAttachment:(IGDirectAttachment *)attachment;
- (void)showResolvedPost:(IGMedia *)post;
@end
