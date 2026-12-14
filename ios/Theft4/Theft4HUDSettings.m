#import "Theft4HUDSettings.h"
#import <QuartzCore/QuartzCore.h>
#include <string.h>

static NSString *const settingsKey = @"Theft4TouchHUDV2";

@implementation Theft4HUDSettings {
    Theft4HUDProfile _profiles[Theft4HUDContextCount];
}

- (instancetype)init {
    if ((self = [super init])) {
        for (int i = 0; i < Theft4HUDContextCount; ++i) [self resetProfile:(Theft4HUDContext)i];
    }
    return self;
}

static double Number(id value, double minimum, double maximum, double fallback) {
    if (![value isKindOfClass:NSNumber.class]) return fallback;
    return theft4_hud_limit([value doubleValue], minimum, maximum, fallback);
}

+ (instancetype)loadSettings {
    Theft4HUDSettings *settings = [self new];
    NSArray *saved = [NSUserDefaults.standardUserDefaults arrayForKey:settingsKey];
    const BOOL legacy = saved == nil;
    if (legacy) saved = [NSUserDefaults.standardUserDefaults arrayForKey:@"Theft4TouchHUDV1"];
    for (NSUInteger i = 0; i < MIN(saved.count, (NSUInteger)Theft4HUDContextCount); ++i) {
        if (![saved[i] isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *entry = saved[i];
        Theft4HUDProfile profile = settings->_profiles[i];
        profile.camera = Number(entry[@"camera"], .4, 2.4, 1);
        profile.movement = Number(entry[@"movement"], .5, 2, 1);
        profile.opacity = Number(entry[@"opacity"], .35, 1, 1);
        if (!legacy && [entry[@"controls"] isKindOfClass:NSArray.class]) {
            NSArray *rows = entry[@"controls"];
            for (NSUInteger j = 0; j < MIN(rows.count, (NSUInteger)Theft4TouchControlCount); ++j) {
                if (![rows[j] isKindOfClass:NSArray.class]) continue;
                NSArray *values = rows[j];
                if (values.count == 0) continue;
                Theft4HUDPlacement placement = {.scale = Number(values[0], .75, 1.65, 1)};
                if (values.count == 3) {
                    placement.x = Number(values[1], 0, 1, -1);
                    placement.y = Number(values[2], 0, 1, -1);
                    placement.positioned = placement.x >= 0 && placement.y >= 0;
                }
                profile.controls[j] = placement;
            }
        }
        settings->_profiles[i] = profile;
    }
    return settings;
}

- (id)copyWithZone:(NSZone *)zone {
    Theft4HUDSettings *copy = [[[self class] allocWithZone:zone] init];
    memcpy(copy->_profiles, _profiles, sizeof(_profiles));
    return copy;
}

- (Theft4HUDProfile)profileForContext:(Theft4HUDContext)context { return _profiles[context]; }
- (void)setProfile:(Theft4HUDProfile)profile forContext:(Theft4HUDContext)context { _profiles[context] = profile; }

- (void)resetProfile:(Theft4HUDContext)context {
    Theft4HUDProfile profile = {.camera = 1, .movement = 1, .opacity = 1};
    for (int i = 0; i < Theft4TouchControlCount; ++i) profile.controls[i].scale = 1;
    _profiles[context] = profile;
}

- (void)saveSettings {
    NSMutableArray *profiles = [NSMutableArray arrayWithCapacity:Theft4HUDContextCount];
    for (int i = 0; i < Theft4HUDContextCount; ++i) {
        const Theft4HUDProfile *profile = &_profiles[i];
        NSMutableArray *rows = [NSMutableArray arrayWithCapacity:Theft4TouchControlCount];
        for (int j = 0; j < Theft4TouchControlCount; ++j) {
            Theft4HUDPlacement p = profile->controls[j];
            [rows addObject:p.positioned ? @[@(p.scale), @(p.x), @(p.y)] : @[@(p.scale)]];
        }
        [profiles addObject:@{@"camera": @(profile->camera), @"movement": @(profile->movement),
                              @"opacity": @(profile->opacity), @"controls": rows}];
    }
    [NSUserDefaults.standardUserDefaults setObject:profiles forKey:settingsKey];
}
@end

NSString *Theft4HUDContextTitle(Theft4HUDContext context) {
    switch (context) {
        case Theft4HUDVehicle: return @"Vehicle";
        case Theft4HUDPhone: return @"Phone";
        case Theft4HUDMenu: return @"Menu";
        default: return @"On foot";
    }
}


NSString *Theft4HUDControlTitle(Theft4HUDContext context, Theft4TouchControl control) {
    static NSString *const foot[Theft4TouchControlCount] = {
        @"Move", @"Camera", @"Pause", @"Interact", @"Cover", @"Aim", @"Enter",
        @"Jump", @"Reload", @"Run", @"Fire", @"Phone", @"Map zoom", @"Prev weapon",
        @"Next weapon", @"Crouch", @"Look behind", @"More", @"Layout",
    };
    static NSString *const vehicle[Theft4TouchControlCount] = {
        [Theft4TouchMove] = @"Steer", [Theft4TouchLB] = @"Fire", [Theft4TouchRB] = @"Handbrake",
        [Theft4TouchLT] = @"Brake", [Theft4TouchRT] = @"Gas", [Theft4TouchY] = @"Exit",
        [Theft4TouchX] = @"Lights", [Theft4TouchB] = @"Cinematic", [Theft4TouchA] = @"Handbrake",
        [Theft4TouchL3] = @"Horn", [Theft4TouchLeft] = @"Prev radio", [Theft4TouchRight] = @"Next radio",
    };
    if (context == Theft4HUDPhone || context == Theft4HUDMenu) {
        static NSString *const navigation[] = {@"Up", @"Down", @"Left", @"Right"};
        if (control >= Theft4TouchUp && control <= Theft4TouchRight) return navigation[control - Theft4TouchUp];
        if (control == Theft4TouchA) return context == Theft4HUDPhone ? @"Answer" : @"Select";
        if (control == Theft4TouchB) return context == Theft4HUDPhone ? @"Hang up" : @"Back";
        if (context == Theft4HUDMenu && control == Theft4TouchLB) return @"Prev tab";
        if (context == Theft4HUDMenu && control == Theft4TouchRB) return @"Next tab";
    }
    return context == Theft4HUDVehicle && vehicle[control] ? vehicle[control] : foot[control];
}

static NSString *ControlIcon(Theft4HUDContext context, Theft4TouchControl control, BOOL expanded) {
    static NSString *const icons[Theft4TouchControlCount] = {
        @"circle.dotted", @"camera.rotate", @"pause.fill", @"hand.tap", @"shield.lefthalf.filled",
        @"scope", @"car.side", @"arrow.up.to.line", @"arrow.clockwise", @"figure.run", @"target",
        @"phone.fill", @"map", @"chevron.backward", @"chevron.forward", @"arrow.down.to.line",
        @"arrow.uturn.backward", @"ellipsis", @"slider.horizontal.3",
    };
    if (control == Theft4TouchMore && expanded) return @"xmark";
    if (context == Theft4HUDVehicle) {
        switch (control) {
            case Theft4TouchLT: return @"minus";
            case Theft4TouchRT: return @"plus";
            case Theft4TouchY: return @"door.right.hand.open";
            case Theft4TouchRB: case Theft4TouchA: return @"hand.raised";
            case Theft4TouchLB: return @"target";
            case Theft4TouchL3: return @"speaker.wave.2.fill";
            case Theft4TouchB: return @"film";
            case Theft4TouchX: return @"headlight.high.beam";
            default: break;
        }
    }
    if (context == Theft4HUDPhone || context == Theft4HUDMenu) {
        static NSString *const directions[] = {@"chevron.up", @"chevron.down", @"chevron.left", @"chevron.right"};
        if (control >= Theft4TouchUp && control <= Theft4TouchRight)
            return directions[control - Theft4TouchUp];
        if (control == Theft4TouchA) return context == Theft4HUDPhone ? @"phone.fill" : @"checkmark";
        if (control == Theft4TouchB) return context == Theft4HUDPhone ? @"phone.down.fill" : @"arrow.turn.up.left";
        if (context == Theft4HUDMenu && control == Theft4TouchLB) return @"chevron.left.2";
        if (context == Theft4HUDMenu && control == Theft4TouchRB) return @"chevron.right.2";
    }
    return icons[control];
}

void Theft4HUDPaintControl(UIButton *button, Theft4HUDContext context, Theft4TouchControl control,
                           BOOL pressed) {
    const BOOL stick = control == Theft4TouchMove;
    const BOOL action = control == Theft4TouchRT || control == Theft4TouchLT ||
        (control == Theft4TouchA && !theft4_hud_uses_camera(context));
    button.layer.cornerRadius = MIN(button.bounds.size.width, button.bounds.size.height) *
        (stick ? .5 : (action ? .33 : .30));
    button.layer.borderWidth = pressed ? 2 : 1;
    button.layer.borderColor = (pressed ? [UIColor colorWithRed:.65 green:1 blue:.87 alpha:1] :
        (action ? [UIColor colorWithRed:.37 green:.86 blue:.72 alpha:.72] :
                  [UIColor colorWithWhite:1 alpha:stick ? .32 : .25])).CGColor;
    button.backgroundColor = pressed ? [UIColor colorWithRed:.12 green:.39 blue:.34 alpha:.96] :
        (action ? [UIColor colorWithRed:.04 green:.18 blue:.17 alpha:.77] :
                  [UIColor colorWithRed:.055 green:.07 blue:.09 alpha:stick ? .28 : .70]);
    button.layer.cornerCurve = kCACornerCurveContinuous;
}

void Theft4HUDConfigureControl(UIButton *button, Theft4HUDContext context, Theft4TouchControl control,
                               BOOL expanded) {
    const CGFloat height = CGRectGetHeight(button.bounds);
    const BOOL stick = control == Theft4TouchMove;
    NSString *title = Theft4HUDControlTitle(context, control);
    if (control == Theft4TouchMore && expanded) title = @"Close extras";
    button.accessibilityLabel = title;
    const BOOL direction = !theft4_hud_uses_camera(context) &&
        control >= Theft4TouchUp && control <= Theft4TouchRight;
    const BOOL compact = control == Theft4TouchMore || control == Theft4TouchStart || direction;
    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.contentInsets = NSDirectionalEdgeInsetsMake(1, 2, 1, 2);
    config.baseForegroundColor = UIColor.whiteColor;
    config.imagePlacement = NSDirectionalRectEdgeTop;
    config.imagePadding = 1;
    const CGFloat icon = fmax(7, fmin(24, height * (compact ? .44 : .37)));
    if (!stick) {
        UIImageSymbolConfiguration *const size = [UIImageSymbolConfiguration configurationWithPointSize:icon
                                                                                                 weight:UIImageSymbolWeightSemibold];
        config.image = [UIImage systemImageNamed:ControlIcon(context, control, expanded) withConfiguration:size];
    }
    if (!stick && !direction && control != Theft4TouchMore && (height >= 37 || !config.image)) {
        config.title = title;
        CGFloat size = fmax(7, fmin(11, height * .21));
        config.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *input) {
            NSMutableDictionary *output = [input mutableCopy];
            output[NSFontAttributeName] = [UIFont systemFontOfSize:size weight:UIFontWeightSemibold];
            return output;
        };
    }
    if (!stick && !config.title && !config.image) config.title = title;
    button.configuration = config;
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
}
