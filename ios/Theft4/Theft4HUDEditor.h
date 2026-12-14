#import <UIKit/UIKit.h>
#import "Theft4HUDSettings.h"

@interface Theft4HUDEditor : UIViewController
- (instancetype)initWithSettings:(Theft4HUDSettings *)settings context:(Theft4HUDContext)context
                       completion:(void (^)(Theft4HUDSettings *settings))completion;
@end
