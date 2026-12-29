#import <UIKit/UIKit.h>
@interface IGStoryEditor : UIViewController
@property (nonatomic, strong) UIImage *original;
@property (nonatomic) BOOL story;
@property (nonatomic, copy) void (^finished)(UIImage *);
@end
