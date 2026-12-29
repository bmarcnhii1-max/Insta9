#import <UIKit/UIKit.h>

@interface IGPhotoPicker : NSObject
- (void)present:(UIImagePickerController *)picker from:(UIViewController *)owner;
- (void)dismiss:(UIImagePickerController *)picker;
- (void)dismiss:(UIImagePickerController *)picker completion:(void (^)(void))done;
@end
