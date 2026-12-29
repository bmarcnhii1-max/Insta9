#import "IGModels.h"

@interface IGDirectAttachment : NSObject
@property (nonatomic, strong) IGMedia *media;
@property (nonatomic, copy) NSString *postID;
@property (nonatomic, copy) NSString *label;
+ (instancetype)fromMessage:(NSDictionary *)raw;
+ (IGMedia *)playableMedia:(NSDictionary *)raw;
@end
