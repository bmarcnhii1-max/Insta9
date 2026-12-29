#import <Foundation/Foundation.h>

BOOL IGWarpEnabled(void);
void IGWarpSetEnabled(BOOL enabled);
NSString *IGWarpStatus(void);
int IGWarpOpen(NSString *host);
NSURL *IGWarpMediaURL(NSURL *source);
@class UIViewController;
void IGWarpSettings(UIViewController *owner);
