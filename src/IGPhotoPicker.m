#import "IGPhotoPicker.h"

@implementation IGPhotoPicker {
    UIPopoverController *_popover;
}

- (void)present:(UIImagePickerController *)picker from:(UIViewController *)owner {
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        _popover = [[UIPopoverController alloc] initWithContentViewController:picker];
        CGRect bounds = owner.view.bounds;
        CGRect anchor = CGRectMake(CGRectGetMidX(bounds), CGRectGetMaxY(bounds) - 48, 1, 1);
        [_popover presentPopoverFromRect:anchor inView:owner.view permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
    } else {
        [owner presentViewController:picker animated:YES completion:nil];
    }
}

- (void)dismiss:(UIImagePickerController *)picker {
    [self dismiss:picker completion:nil];
}
- (void)dismiss:(UIImagePickerController *)picker completion:(void (^)(void))done {
    if (_popover) {
        [_popover dismissPopoverAnimated:!done];
        _popover = nil;
        if (done) dispatch_async(dispatch_get_main_queue(),done);
    } else {
        [picker dismissViewControllerAnimated:YES completion:done];
    }
}

- (void)dealloc {
    if (_popover.popoverVisible) [_popover dismissPopoverAnimated:NO];
}
@end
