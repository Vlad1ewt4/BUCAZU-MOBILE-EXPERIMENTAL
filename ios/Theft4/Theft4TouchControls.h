#import <UIKit/UIKit.h>
@class Theft4HUDSettings;

// UIKit-only adapter; no XeniOS emulator, renderer or editor dependency.
@interface Theft4TouchControls : UIView
@property(nonatomic, getter=isActive) BOOL active;
@property(nonatomic, strong) Theft4HUDSettings *hudSettings;
@property(nonatomic, copy) void (^editLayout)(void);
- (void)releaseAllTouches;
@end
