#import "Theft4TouchControls.h"
#import "Theft4HUDSettings.h"
#import <QuartzCore/QuartzCore.h>
#include "theft4_touch_input.h"

static const uint16_t gameButtons[Theft4TouchControlCount] = {
    [Theft4TouchBack] = 0x20, [Theft4TouchStart] = 0x10,
    [Theft4TouchLB] = 0x100, [Theft4TouchRB] = 0x200,
    [Theft4TouchY] = 0x8000, [Theft4TouchX] = 0x4000,
    [Theft4TouchB] = 0x2000, [Theft4TouchA] = 0x1000,
    [Theft4TouchUp] = 0x1, [Theft4TouchDown] = 0x2,
    [Theft4TouchLeft] = 0x4, [Theft4TouchRight] = 0x8,
    [Theft4TouchL3] = 0x40, [Theft4TouchR3] = 0x80,
};
static const NSInteger cameraCapture = -1;
static NSString *const hudContextChanged = @"Theft4HUDContextChanged";

static void NotifyContextChanged(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:hudContextChanged object:nil];
    });
}

static CGRect ViewRect(Theft4TouchRect rect, CGPoint origin) {
    return CGRectMake(origin.x + rect.x, origin.y + rect.y, rect.width, rect.height);
}

static CGRect HitRect(CGRect frame, CGFloat minimum) {
    return CGRectInset(frame, -MAX(0, (minimum - CGRectGetWidth(frame)) * .5),
                              -MAX(0, (minimum - CGRectGetHeight(frame)) * .5));
}

@implementation Theft4TouchControls {
    NSArray<UIButton *> *_controls;
    NSMapTable<UITouch *, NSNumber *> *_captures;
    UITouch *_movementTouch, *_cameraTouch;
    UIView *_knob;
    UIImpactFeedbackGenerator *_feedback;
    uint32_t _pressed, _visible;
    CGRect _safeArea, _movementArea, _stickOrigins;
    CGPoint _stickHome, _stickOrigin, _movementOrigin, _lastCameraPoint;
    Theft4HUDContext _context;
    Theft4HUDProfile _profile;
    Theft4TouchLayout _layout;
    BOOL _expanded, _dirty;
}

@synthesize hudSettings = _hudSettings;

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.multipleTouchEnabled = YES;
        self.hidden = YES;
        self.accessibilityIdentifier = @"game.touchControls";
        _hudSettings = [Theft4HUDSettings loadSettings];
        _profile = [_hudSettings profileForContext:Theft4HUDOnFoot];
        _dirty = YES;
        _captures = [NSMapTable strongToStrongObjectsMapTable];
        NSMutableArray<UIButton *> *controls = [NSMutableArray arrayWithCapacity:Theft4TouchControlCount];
        for (NSInteger i = 0; i < Theft4TouchControlCount; ++i) {
            UIButton *control = [UIButton buttonWithType:UIButtonTypeSystem];
            control.userInteractionEnabled = NO;
            control.isAccessibilityElement = NO;
            [controls addObject:control];
            [self addSubview:control];
        }
        _controls = [controls copy];
        _knob = [UIView new];
        _knob.userInteractionEnabled = NO;
        _knob.backgroundColor = [UIColor colorWithRed:.69 green:.91 blue:.85 alpha:.82];
        [self addSubview:_knob];
        _feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(contextChanged:)
                                                   name:hudContextChanged object:nil];
    }
    return self;
}

- (void)updateVisibility {
    _visible = theft4_hud_visible(_layout, _expanded);
    for (NSInteger i = 0; i < Theft4TouchControlCount; ++i)
        _controls[i].hidden = (_visible & (UINT32_C(1) << i)) == 0;
    _knob.hidden = _controls[Theft4TouchMove].hidden;
    Theft4HUDConfigureControl(_controls[Theft4TouchMore], _context, Theft4TouchMore, _expanded);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    const CGRect safe = UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets);
    if (!_dirty && CGRectEqualToRect(safe, _safeArea)) return;
    [self releaseAllTouches];
    _safeArea = safe;
    _dirty = NO;
    _layout = theft4_hud_layout(safe.size.width, safe.size.height, _context, &_profile);
    for (NSInteger i = 0; i < Theft4TouchControlCount; ++i) {
        UIButton *control = _controls[i];
        control.frame = ViewRect(_layout.controls[i], safe.origin);
        control.alpha = _profile.opacity;
        Theft4HUDConfigureControl(control, _context, (Theft4TouchControl)i, _expanded);
        Theft4HUDPaintControl(control, _context, (Theft4TouchControl)i, NO);
    }
    _movementArea = ViewRect(_layout.movementArea, safe.origin);
    _stickOrigins = ViewRect(_layout.stickOrigins, safe.origin);
    _stickHome = _controls[Theft4TouchMove].center;
    _stickOrigin = _stickHome;
    const CGFloat diameter = _controls[Theft4TouchMove].bounds.size.width * .35;
    _knob.bounds = CGRectMake(0, 0, diameter, diameter);
    _knob.layer.cornerRadius = diameter * .5;
    _knob.center = _stickHome;
    _knob.alpha = _profile.opacity * .65;
    [self updateVisibility];
}

- (void)refreshProfile {
    [self releaseAllTouches];
    _context = theft4_touch_context();
    _profile = [_hudSettings profileForContext:_context];
    _expanded = NO;
    _dirty = YES;
    [self setNeedsLayout];
}

- (void)contextChanged:(NSNotification *)notification {
    if (_active && _context != theft4_touch_context()) [self refreshProfile];
}

- (void)setHudSettings:(Theft4HUDSettings *)settings {
    _hudSettings = settings;
    [self refreshProfile];
}

- (void)setActive:(BOOL)active {
    if (_active == active) return;
    _active = active;
    self.hidden = !active;
    theft4_touch_observe_context(active ? NotifyContextChanged : NULL);
    if (active) [self refreshProfile];
    else [self releaseAllTouches];
}

- (void)paintPressed:(uint32_t)pressed {
    uint32_t changed = _pressed ^ pressed;
    while (changed) {
        const unsigned control = (unsigned)__builtin_ctz(changed);
        Theft4HUDPaintControl(_controls[control], _context, (Theft4TouchControl)control,
                              (pressed & (UINT32_C(1) << control)) != 0);
        changed &= changed - 1;
    }
    _pressed = pressed;
}

- (void)resetStick {
    _stickOrigin = _stickHome;
    _controls[Theft4TouchMove].center = _stickHome;
    _knob.center = _stickHome;
    _knob.alpha = _profile.opacity * .65;
}

- (void)releaseAllTouches {
    [_captures removeAllObjects];
    _movementTouch = _cameraTouch = nil;
    theft4_touch_reset();
    [self resetStick];
    [self paintPressed:0];
}

- (NSInteger)buttonAtPoint:(CGPoint)point {
    NSInteger best = cameraCapture;
    BOOL insideBest = NO;
    CGFloat distanceBest = CGFLOAT_MAX;
    uint32_t visible = _visible & ~theft4_hud_bit(Theft4TouchMove);
    while (visible) {
        const unsigned i = (unsigned)__builtin_ctz(visible);
        visible &= visible - 1;
        const CGRect frame = _controls[i].frame;
        const BOOL inside = CGRectContainsPoint(frame, point);
        const CGFloat minimum = (i == Theft4TouchStart || i >= Theft4TouchMore) ? 32 : 44;
        if (!inside && (insideBest || !CGRectContainsPoint(HitRect(frame, minimum), point))) continue;
        const CGFloat dx = point.x - CGRectGetMidX(frame), dy = point.y - CGRectGetMidY(frame);
        const CGFloat distance = dx * dx + dy * dy;
        if ((inside && !insideBest) || (inside == insideBest && distance < distanceBest)) {
            best = i;
            distanceBest = distance;
            insideBest = inside;
        }
    }
    return best;
}

- (void)toggleExtras {
    _expanded = !_expanded;
    [self updateVisibility];
    if (_expanded) return;
    for (UITouch *touch in _captures.keyEnumerator.allObjects) {
        const NSInteger control = [_captures objectForKey:touch].integerValue;
        if (control < 0 || (_visible & (UINT32_C(1) << control))) continue;
        if (touch == _movementTouch) { _movementTouch = nil; [self resetStick]; }
        if (touch == _cameraTouch) { _cameraTouch = nil; theft4_touch_cancel_look(); }
        [_captures removeObjectForKey:touch];
    }
    [self publishPadCancelled:YES];
}

- (void)beginMovement:(UITouch *)touch at:(CGPoint)point {
    _movementTouch = touch;
    _movementOrigin = point;
    _stickOrigin = CGPointMake(
        MAX(CGRectGetMinX(_stickOrigins), MIN(CGRectGetMaxX(_stickOrigins), point.x)),
        MAX(CGRectGetMinY(_stickOrigins), MIN(CGRectGetMaxY(_stickOrigins), point.y)));
    _controls[Theft4TouchMove].center = _stickOrigin;
    _knob.alpha = _profile.opacity;
}

- (void)beginCamera:(UITouch *)touch at:(CGPoint)point {
    _cameraTouch = touch;
    _lastCameraPoint = point;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_active) return;
    if (_context != theft4_touch_context()) [self refreshProfile];
    if (_dirty) [self layoutIfNeeded];
    for (UITouch *touch in touches) {
        const CGPoint point = [touch locationInView:self];
        NSInteger control = [self buttonAtPoint:point];
        if (control == Theft4TouchSettings) {
            [self releaseAllTouches];
            if (self.editLayout) self.editLayout();
            return;
        }
        if (control == Theft4TouchMore) {
            [self toggleExtras];
            continue;
        }
        if (control == cameraCapture) {
            if ((_visible & theft4_hud_bit(Theft4TouchMove)) && CGRectContainsPoint(_movementArea, point)) {
                if (_movementTouch) continue;
                [self beginMovement:touch at:point];
                control = Theft4TouchMove;
            } else {
                if (!theft4_hud_uses_camera(_context) || _cameraTouch) continue;
                [self beginCamera:touch at:point];
            }
        } else {
            if (_context == Theft4HUDOnFoot && !_cameraTouch &&
                (control == Theft4TouchRT || control == Theft4TouchLT)) [self beginCamera:touch at:point];
            [_feedback impactOccurredWithIntensity:.45];
        }
        [_captures setObject:@(control) forKey:touch];
    }
    [self publishPadCancelled:NO];
}

- (void)lookToPoint:(CGPoint)point {
    const double gain = _profile.camera / 18;
    theft4_touch_add_look((point.x - _lastCameraPoint.x) * gain,
                         (_lastCameraPoint.y - point.y) * gain);
    _lastCameraPoint = point;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_active) return;
    if (_cameraTouch && [touches containsObject:_cameraTouch])
        [self lookToPoint:[_cameraTouch locationInView:self]];
    if (_movementTouch && [touches containsObject:_movementTouch]) [self publishPadCancelled:NO];
}

- (void)finishTouches:(NSSet<UITouch *> *)touches cancelled:(BOOL)cancelled {
    if (!_active) return;
    for (UITouch *touch in touches) {
        if (touch == _cameraTouch) {
            if (cancelled) theft4_touch_cancel_look();
            else [self lookToPoint:[touch locationInView:self]];
            _cameraTouch = nil;
        }
        if (touch == _movementTouch) {
            _movementTouch = nil;
            [self resetStick];
        }
        [_captures removeObjectForKey:touch];
    }
    [self publishPadCancelled:cancelled];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self finishTouches:touches cancelled:NO];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self finishTouches:touches cancelled:YES];
}

- (void)publishPadCancelled:(BOOL)cancelled {
    theft4_touch_pad state = {0};
    uint32_t pressed = 0;
    for (UITouch *touch in _captures) {
        const NSInteger i = [_captures objectForKey:touch].integerValue;
        if (i < 0) continue;
        pressed |= UINT32_C(1) << i;
        state.buttons |= gameButtons[i];
        if (i == Theft4TouchLT) state.left_trigger = 255;
        if (i == Theft4TouchRT) state.right_trigger = 255;
    }
    if (_movementTouch) {
        const CGPoint point = [_movementTouch locationInView:self];
        const double radius = MAX(1, _controls[Theft4TouchMove].bounds.size.width * .5);
        const double x = (point.x - _movementOrigin.x) / radius;
        const double y = (_movementOrigin.y - point.y) / radius;
        const double length = hypot(x, y);
        const double strength = fmax(0, fmin(1, (length - .13) / .87) * _profile.movement);
        const double gain = length > 0 ? fmin(1, strength) / length : 0;
        state.lx = (int16_t)lround(x * gain * 32767);
        state.ly = (int16_t)lround(y * gain * 32767);
        const double travel = radius * .63 / fmax(1, length);
        _knob.center = CGPointMake(_stickOrigin.x + x * travel, _stickOrigin.y - y * travel);
    }
    [self paintPressed:pressed];
    if (cancelled) theft4_touch_cancel(state);
    else theft4_touch_store(state);
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    if (_active) {
        theft4_touch_observe_context(NULL);
        theft4_touch_reset();
    }
}
@end
