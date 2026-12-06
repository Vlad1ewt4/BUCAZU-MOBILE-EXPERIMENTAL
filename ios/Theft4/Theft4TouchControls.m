// Layout and analog math adapted from XeniOS touch_layout_ios_defaults.cc and
// touch_input_resolver.cc, copyright 2026 Ben Vanik. BSD-3-Clause; see bundled
// XeniOS-Touch-LICENSE.txt. UIKit capture/bridge integration is Theft4-specific.
#import "Theft4TouchControls.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include "theft4_touch_input.h"

typedef struct { const char *label; CGFloat x, y, w, h; uint16_t button; int trigger; } PadControl;
// XeniOS FPS Compact normalized positions, with explicit D-pad / stick-click
// buttons instead of its editor's combined ring and secondary tap gestures.
static const PadControl controls[] = {
    {"Move", .055, .56, .190, .315, 0, 0},
    {"Back", .390, .045, .080, .112, 0x20, 0},
    {"Start", .495, .045, .085, .112, 0x10, 0},
    {"LB", .660, .050, .085, .112, 0x100, 0},
    {"RB", .765, .050, .085, .112, 0x200, 0},
    {"LT", .095, .405, .120, .110, 0, 1},
    {"Y", .760, .455, .065, .115, 0x8000, 0},
    {"X", .700, .585, .065, .115, 0x4000, 0},
    {"B", .820, .585, .065, .115, 0x2000, 0},
    {"A", .760, .715, .065, .115, 0x1000, 0},
    {"RT", .860, .405, .120, .110, 0, 2},
    {"↑", .315, .68, .055, .085, 0x1, 0},
    {"↓", .315, .86, .055, .085, 0x2, 0},
    {"←", .258, .77, .055, .085, 0x4, 0},
    {"→", .372, .77, .055, .085, 0x8, 0},
    {"L3", .440, .85, .065, .10, 0x40, 0},
    {"R3", .530, .85, .065, .10, 0x80, 0},
};
static const NSInteger controlCount = sizeof(controls) / sizeof(controls[0]);

@interface Theft4TouchControls () {
    NSMutableArray<UILabel *> *_labels;
    NSMapTable<UITouch *, NSNumber *> *_captures;
    UIView *_stickKnob;
    NSTimer *_lookTimer;
    CGPoint _lookDelta;
    int16_t _lookX, _lookY;
    CFTimeInterval _lastTick;
    CGRect _lastBounds;
    UIEdgeInsets _lastInsets;
    NSMutableArray<NSMutableArray<NSNumber *> *> *_hudLayout;
    UIButton *_hudButton;
    UIView *_hudEditor;
    UILabel *_selectedTitle;
    UISlider *_sizeSlider, *_opacitySlider, *_horizontalSlider, *_verticalSlider, *_deadzoneSlider;
    UISwitch *_invertSwitch;
    UISegmentedControl *_profileControl;
    UITouch *_editTouch;
    NSInteger _selectedControl, _hudProfile;
    BOOL _editorOnLeft, _invertY;
    CGFloat _sensitivityX, _sensitivityY, _deadzone;
    UIColor *_idleColor, *_pressedColor;
}
@end

@implementation Theft4TouchControls
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.multipleTouchEnabled = YES;
        self.hidden = YES;
        self.accessibilityIdentifier = @"game.touchControls";
        _captures = [NSMapTable strongToStrongObjectsMapTable];
        _labels = [NSMutableArray new];
        _idleColor = [UIColor colorWithRed:.04 green:.07 blue:.10 alpha:.42];
        _pressedColor = [UIColor colorWithRed:1 green:.68 blue:.22 alpha:.65];
        _selectedControl = 0;
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        _hudProfile = [defaults integerForKey:@"BucazuHUD.profile"] == 1 ? 1 : 0;
        _sensitivityX = [defaults objectForKey:@"BucazuHUD.sensitivityX"] ?
            MAX(.25, MIN(3, [defaults doubleForKey:@"BucazuHUD.sensitivityX"])) : 1;
        _sensitivityY = [defaults objectForKey:@"BucazuHUD.sensitivityY"] ?
            MAX(.25, MIN(3, [defaults doubleForKey:@"BucazuHUD.sensitivityY"])) : 1;
        _deadzone = [defaults objectForKey:@"BucazuHUD.deadzone"] ?
            MAX(0, MIN(.35, [defaults doubleForKey:@"BucazuHUD.deadzone"])) : .14;
        _invertY = [defaults boolForKey:@"BucazuHUD.invertY"];
        [self loadHUDProfile];
        for (NSInteger i = 0; i < controlCount; ++i) {
            UILabel *label = [UILabel new];
            label.text = [NSString stringWithUTF8String:controls[i].label];
            label.textAlignment = NSTextAlignmentCenter;
            label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightHeavy];
            label.minimumScaleFactor = .55;
            label.accessibilityLabel = label.text;
            label.adjustsFontSizeToFitWidth = YES;
            label.textColor = UIColor.whiteColor;
            label.backgroundColor = _idleColor;
            label.layer.borderColor = [UIColor colorWithWhite:1 alpha:.70].CGColor;
            label.layer.borderWidth = 1.25;
            label.layer.masksToBounds = YES;
            label.userInteractionEnabled = NO;
            [_labels addObject:label];
            [self addSubview:label];
        }
        _stickKnob = [UIView new];
        _stickKnob.userInteractionEnabled = NO;
        _stickKnob.backgroundColor = [UIColor colorWithRed:1 green:.78 blue:.38 alpha:.60];
        [self addSubview:_stickKnob];
        [self createHUDEditor];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (!CGRectEqualToRect(_lastBounds, self.bounds) ||
        !UIEdgeInsetsEqualToEdgeInsets(_lastInsets, self.safeAreaInsets)) {
        [self releaseAllTouches];
        _lastBounds = self.bounds;
        _lastInsets = self.safeAreaInsets;
    }
    CGRect area = UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets);
    for (NSInteger i = 0; i < controlCount; ++i) {
        PadControl c = controls[i];
        NSArray<NSNumber *> *setting = _hudLayout[i];
        CGFloat scale = setting[2].doubleValue;
        CGFloat w = MIN(area.size.width, MAX(30, c.w * area.size.width * scale));
        CGFloat h = MIN(area.size.height, MAX(30, c.h * area.size.height * scale));
        if (i == 0 || (i >= 6 && i <= 9)) w = h = MIN(w, h);
        CGFloat x = MAX(0, MIN(area.size.width - w, setting[0].doubleValue * area.size.width));
        CGFloat y = MAX(0, MIN(area.size.height - h, setting[1].doubleValue * area.size.height));
        _labels[i].frame = CGRectMake(area.origin.x + x, area.origin.y + y, w, h);
        _labels[i].alpha = setting[3].doubleValue;
        _labels[i].layer.cornerRadius = MIN(w, h) / 2;
    }
    CGFloat diameter = _labels[0].bounds.size.width * .36;
    _stickKnob.bounds = CGRectMake(0, 0, diameter, diameter);
    _stickKnob.layer.cornerRadius = diameter / 2;
    _stickKnob.center = _labels[0].center;
    _stickKnob.alpha = _labels[0].alpha;
    _hudButton.frame = CGRectMake(CGRectGetMinX(area)+8, CGRectGetMinY(area)+5, 54, 32);
    CGFloat editorWidth = MIN(264, area.size.width * .45);
    CGFloat editorHeight = MAX(0, area.size.height - 12);
    _hudEditor.frame = CGRectMake(_editorOnLeft ? CGRectGetMinX(area)+8 : CGRectGetMaxX(area)-editorWidth-8,
        CGRectGetMinY(area)+6, editorWidth, editorHeight);
    [self bringSubviewToFront:_hudButton];
    [self bringSubviewToFront:_hudEditor];
}
- (void)setActive:(BOOL)active {
    if (_active == active) return;
    _active = active;
    self.hidden = !active;
    if (!active && !_hudEditor.hidden) [self closeHUDEditor];
    [self releaseAllTouches];
    [_lookTimer invalidate];
    _lookTimer = nil;
    if (active) {
        _lastTick = CACurrentMediaTime();
        __weak Theft4TouchControls *weakSelf = self;
        _lookTimer = [NSTimer timerWithTimeInterval:1.0 / 60.0 repeats:YES
            block:^(NSTimer *timer) { [weakSelf publishTouchState]; }];
        [NSRunLoop.mainRunLoop addTimer:_lookTimer forMode:NSRunLoopCommonModes];
    }
}
- (void)releaseAllTouches {
    [_captures removeAllObjects];
    _editTouch = nil;
    _lookDelta = CGPointZero;
    _lookX = _lookY = 0;
    theft4_touch_reset();
    _stickKnob.center = _labels[0].center;
    for (UILabel *label in _labels)
        if (label.backgroundColor != _idleColor) label.backgroundColor = _idleColor;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_active) return;
    if (!_hudEditor.hidden) {
        if (_editTouch) return;
        for (UITouch *touch in touches) {
            CGPoint point = [touch locationInView:self];
            for (NSInteger i = controlCount - 1; i >= 0; --i) {
                if (!CGRectContainsPoint(_labels[i].frame, point)) continue;
                _selectedControl = i; _editTouch = touch;
                [self refreshHUDSelection];
                return;
            }
        }
        return;
    }
    for (UITouch *touch in touches) {
        CGPoint p = [touch locationInView:self];
        NSInteger capture = -1; // Unoccupied background is swipe-to-look.
        for (NSInteger i = controlCount - 1; i >= 0; --i) {
            if (CGRectContainsPoint(_labels[i].frame, p)) { capture = i; break; }
        }
        // Only one movement and one look capture; buttons are independently held.
        if ((capture == 0 || capture == -1) &&
            [[_captures.objectEnumerator allObjects] containsObject:@(capture)]) continue;
        [_captures setObject:@(capture) forKey:touch];
    }
    [self publishButtonsAndMovement];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_active) return;
    if (!_hudEditor.hidden) {
        if (_editTouch && [touches containsObject:_editTouch]) {
            CGRect area = UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets);
            if (area.size.width <= 0 || area.size.height <= 0) return;
            CGRect frame = _labels[_selectedControl].frame;
            CGPoint point = [_editTouch locationInView:self];
            CGPoint previous = [_editTouch previousLocationInView:self];
            CGFloat x = MAX(0, MIN(area.size.width-frame.size.width,
                frame.origin.x-area.origin.x+point.x-previous.x));
            CGFloat y = MAX(0, MIN(area.size.height-frame.size.height,
                frame.origin.y-area.origin.y+point.y-previous.y));
            _hudLayout[_selectedControl][0] = @(x / area.size.width);
            _hudLayout[_selectedControl][1] = @(y / area.size.height);
            [self setNeedsLayout]; [self layoutIfNeeded];
        }
        return;
    }
    for (UITouch *touch in touches) {
        NSNumber *capture = [_captures objectForKey:touch];
        if (capture && capture.integerValue == -1) {
            CGPoint p = [touch locationInView:self], previous = [touch previousLocationInView:self];
            _lookDelta.x += p.x - previous.x;
            _lookDelta.y += p.y - previous.y;
        }
    }
    [self publishButtonsAndMovement];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_hudEditor.hidden) {
        if (_editTouch && [touches containsObject:_editTouch]) {
            _editTouch = nil; [self saveHUDProfile];
        }
        return;
    }
    for (UITouch *touch in touches) {
        if ([[_captures objectForKey:touch] isEqual:@(-1)]) {
            _lookDelta = CGPointZero;
            _lookX = _lookY = 0;
        }
        [_captures removeObjectForKey:touch];
    }
    [self publishButtonsAndMovement];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self touchesEnded:touches withEvent:event];
}
- (theft4_touch_pad)buttonsAndMovement {
    theft4_touch_pad state = {0};
    uint32_t pressedControls = 0;
    CGPoint stickCenter = _labels[0].center;
    for (UITouch *touch in _captures) {
        NSInteger i = [[_captures objectForKey:touch] integerValue];
        if (i < 0) continue;
        CGPoint p = [touch locationInView:self];
        if (i == 0) {
            CGPoint center = _labels[0].center;
            CGFloat radius = MAX(1, _labels[0].bounds.size.width * .48);
            CGFloat x = (p.x - center.x) / radius, y = (center.y - p.y) / radius;
            CGFloat magnitude = hypot(x, y);
            CGFloat strength = MIN(1, MAX(0, (magnitude - _deadzone) / (1 - _deadzone)));
            if (magnitude > 0) { x = x / magnitude * strength; y = y / magnitude * strength; }
            state.lx = (int16_t)lround(x * 32767);
            state.ly = (int16_t)lround(y * 32767);
            stickCenter = CGPointMake(center.x + x * radius * .65, center.y - y * radius * .65);
            pressedControls |= 1u;
        } else if (CGRectContainsPoint(CGRectInset(_labels[i].frame, -10, -10), p)) {
            state.buttons |= controls[i].button;
            if (controls[i].trigger == 1) state.left_trigger = 255;
            if (controls[i].trigger == 2) state.right_trigger = 255;
            pressedControls |= (1u << i);
        }
    }
    if (!CGPointEqualToPoint(_stickKnob.center, stickCenter)) _stickKnob.center = stickCenter;
    for (NSInteger i = 0; i < controlCount; ++i) {
        UIColor *color = (pressedControls & (1u << i)) ? _pressedColor : _idleColor;
        if (_labels[i].backgroundColor != color) _labels[i].backgroundColor = color;
    }
    return state;
}
- (void)publishButtonsAndMovement {
    // Immediate releases/buttons; camera deltas are consumed only by the timer.
    theft4_touch_pad state = [self buttonsAndMovement];
    state.rx = _lookX;
    state.ry = _lookY;
    theft4_touch_store(state);
}
- (void)publishTouchState {
    if (!_active || !_hudEditor.hidden) return;
    theft4_touch_pad state = [self buttonsAndMovement];
    CFTimeInterval now = CACurrentMediaTime();
    double elapsed = MAX(1.0 / 240.0, now - _lastTick);
    _lastTick = now;
    // Normalize swipe distance to a 60 Hz sample, independent of touch delivery.
    double scale = 1.0 / (18.0 * elapsed * 60.0);
    state.rx = (int16_t)lround(MAX(-1, MIN(1, _lookDelta.x * scale * _sensitivityX)) * 32767);
    state.ry = (int16_t)lround(MAX(-1, MIN(1, -_lookDelta.y * scale * _sensitivityY * (_invertY ? -1 : 1))) * 32767);
    _lookX = state.rx;
    _lookY = state.ry;
    _lookDelta = CGPointZero;
    theft4_touch_store(state);
}
- (NSString *)hudProfileKey {
    return _hudProfile ? @"BucazuHUD.drive.v1" : @"BucazuHUD.walk.v1";
}
- (void)loadHUDProfile {
    NSArray *stored = [NSUserDefaults.standardUserDefaults arrayForKey:[self hudProfileKey]];
    _hudLayout = [NSMutableArray arrayWithCapacity:controlCount];
    for (NSInteger i = 0; i < controlCount; ++i) {
        PadControl c = controls[i];
        // Manual walk/drive layouts retain the original Xbox button mapping.
        CGFloat x = c.x, y = c.y;
        if (_hudProfile && i == 5) { x = .18; y = .32; }
        if (_hudProfile && i == 10) { x = .84; y = .34; }
        NSMutableArray<NSNumber *> *entry = [@[@(x), @(y), @1.0, @.85] mutableCopy];
        if (stored.count == controlCount && [stored[i] isKindOfClass:NSArray.class]) {
            NSArray *candidate = stored[i];
            if (candidate.count == 4) {
                BOOL valid = YES;
                for (id number in candidate) if (![number isKindOfClass:NSNumber.class] || !isfinite([number doubleValue])) valid = NO;
                if (valid) entry = [@[@(MAX(0,MIN(1,[candidate[0] doubleValue]))),
                    @(MAX(0,MIN(1,[candidate[1] doubleValue]))),
                    @(MAX(.65,MIN(1.8,[candidate[2] doubleValue]))),
                    @(MAX(.25,MIN(1,[candidate[3] doubleValue])))] mutableCopy];
            }
        }
        [_hudLayout addObject:entry];
    }
}
- (void)saveHUDProfile {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d setObject:_hudLayout forKey:[self hudProfileKey]];
    [d setInteger:_hudProfile forKey:@"BucazuHUD.profile"];
    [d setDouble:_sensitivityX forKey:@"BucazuHUD.sensitivityX"];
    [d setDouble:_sensitivityY forKey:@"BucazuHUD.sensitivityY"];
    [d setDouble:_deadzone forKey:@"BucazuHUD.deadzone"];
    [d setBool:_invertY forKey:@"BucazuHUD.invertY"];
}
- (UIButton *)hudAction:(NSString *)title selector:(SEL)selector {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    button.backgroundColor = [UIColor colorWithWhite:1 alpha:.12];
    button.layer.cornerRadius = 10;
    [button addTarget:self action:selector forControlEvents:UIControlEventTouchUpInside];
    return button;
}
- (UILabel *)hudText:(NSString *)title {
    UILabel *label = [UILabel new]; label.text = title;
    label.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    label.textColor = UIColor.whiteColor;
    label.numberOfLines = 0; return label;
}
- (UISlider *)hudSlider:(NSString *)title min:(float)min max:(float)max stack:(UIStackView *)stack {
    [stack addArrangedSubview:[self hudText:title]];
    UISlider *slider = [UISlider new]; slider.minimumValue = min; slider.maximumValue = max;
    slider.minimumTrackTintColor = [UIColor colorWithRed:1 green:.68 blue:.22 alpha:1];
    slider.accessibilityLabel = title;
    [slider addTarget:self action:@selector(hudSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:slider];
    return slider;
}
- (void)createHUDEditor {
    _hudButton = [self hudAction:@"HUD" selector:@selector(openHUDEditor)];
    _hudButton.accessibilityLabel = @"Customize touch controls";
    [self addSubview:_hudButton];
    _hudEditor = [UIView new]; _hudEditor.hidden = YES;
    _hudEditor.backgroundColor = [UIColor colorWithRed:.045 green:.065 blue:.09 alpha:.98];
    _hudEditor.layer.cornerRadius = 14; _hudEditor.clipsToBounds = YES;
    [self addSubview:_hudEditor];
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [_hudEditor addSubview:scroll];
    UIStackView *stack = [UIStackView new]; stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 6; stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:_hudEditor.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:_hudEditor.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:_hudEditor.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:_hudEditor.bottomAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:12],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-12],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:10],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-10],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-24]]];
    UIStackView *actions = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self hudAction:@"DONE" selector:@selector(closeHUDEditor)],
        [self hudAction:@"SWAP" selector:@selector(swapHUDEditorSide)]]];
    actions.distribution = UIStackViewDistributionFillEqually; actions.spacing = 6;
    [actions.heightAnchor constraintEqualToConstant:34].active = YES;
    [stack addArrangedSubview:actions];
    [stack addArrangedSubview:[self hudText:@"BUCAZU / CONTROL STUDIO"]];
    _profileControl = [[UISegmentedControl alloc] initWithItems:@[@"Walk", @"Drive"]];
    _profileControl.selectedSegmentIndex = _hudProfile;
    [_profileControl setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.whiteColor} forState:UIControlStateNormal];
    [_profileControl setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.blackColor} forState:UIControlStateSelected];
    _profileControl.selectedSegmentTintColor = [UIColor colorWithRed:1 green:.68 blue:.22 alpha:1];
    [_profileControl addTarget:self action:@selector(hudProfileChanged:) forControlEvents:UIControlEventValueChanged];
    [stack addArrangedSubview:_profileControl];
    [stack addArrangedSubview:[self hudText:@"Tap or drag a control. Swap moves this panel."]];
    _selectedTitle = [self hudText:@"Selected: Move"]; [stack addArrangedSubview:_selectedTitle];
    _sizeSlider = [self hudSlider:@"Button size" min:.65 max:1.8 stack:stack];
    _opacitySlider = [self hudSlider:@"Button opacity" min:.25 max:1 stack:stack];
    _horizontalSlider = [self hudSlider:@"Horizontal camera" min:.25 max:3 stack:stack];
    _verticalSlider = [self hudSlider:@"Vertical camera" min:.25 max:3 stack:stack];
    _deadzoneSlider = [self hudSlider:@"Movement dead zone" min:0 max:.35 stack:stack];
    _horizontalSlider.value = _sensitivityX; _verticalSlider.value = _sensitivityY; _deadzoneSlider.value = _deadzone;
    _invertSwitch = [UISwitch new]; _invertSwitch.on = _invertY;
    [_invertSwitch addTarget:self action:@selector(hudInvertChanged:) forControlEvents:UIControlEventValueChanged];
    UIStackView *invertRow = [[UIStackView alloc] initWithArrangedSubviews:@[[self hudText:@"Invert camera Y"], _invertSwitch]];
    invertRow.alignment = UIStackViewAlignmentCenter; [stack addArrangedSubview:invertRow];
    UIButton *reset = [self hudAction:@"RESET CURRENT LAYOUT" selector:@selector(resetHUDLayout)];
    [reset.heightAnchor constraintEqualToConstant:36].active = YES; [stack addArrangedSubview:reset];
    [self refreshHUDSelection];
}
- (void)refreshHUDSelection {
    _selectedTitle.text = [NSString stringWithFormat:@"Selected: %@", _labels[_selectedControl].text];
    _sizeSlider.value = _hudLayout[_selectedControl][2].floatValue;
    _opacitySlider.value = _hudLayout[_selectedControl][3].floatValue;
    for (NSInteger i = 0; i < controlCount; ++i) {
        BOOL selected = !_hudEditor.hidden && i == _selectedControl;
        _labels[i].layer.borderWidth = selected ? 2.5 : 1.25;
        _labels[i].layer.borderColor = selected ? _pressedColor.CGColor : [UIColor colorWithWhite:1 alpha:.70].CGColor;
    }
}
- (void)openHUDEditor {
    if (!_active || !_hudEditor.hidden) return;
    [self releaseAllTouches]; _editTouch = nil;
    _hudEditor.hidden = NO; _hudButton.hidden = YES;
    [self refreshHUDSelection]; [self setNeedsLayout];
}
- (void)closeHUDEditor {
    _editTouch = nil; _hudEditor.hidden = YES; _hudButton.hidden = NO;
    [self saveHUDProfile]; [self refreshHUDSelection]; [self releaseAllTouches];
    _lastTick = CACurrentMediaTime();
}
- (void)swapHUDEditorSide { _editorOnLeft = !_editorOnLeft; [self setNeedsLayout]; }
- (void)hudSliderChanged:(UISlider *)slider {
    if (slider == _sizeSlider) _hudLayout[_selectedControl][2] = @(slider.value);
    else if (slider == _opacitySlider) _hudLayout[_selectedControl][3] = @(slider.value);
    else if (slider == _horizontalSlider) _sensitivityX = slider.value;
    else if (slider == _verticalSlider) _sensitivityY = slider.value;
    else if (slider == _deadzoneSlider) _deadzone = slider.value;
    [self setNeedsLayout];
}
- (void)hudInvertChanged:(UISwitch *)toggle { _invertY = toggle.on; }
- (void)hudProfileChanged:(UISegmentedControl *)control {
    [self saveHUDProfile]; _editTouch = nil; _hudProfile = control.selectedSegmentIndex == 1 ? 1 : 0;
    [self loadHUDProfile]; [self refreshHUDSelection]; [self setNeedsLayout];
}
- (void)resetHUDLayout {
    _editTouch = nil;
    [NSUserDefaults.standardUserDefaults removeObjectForKey:[self hudProfileKey]];
    [self loadHUDProfile]; [self refreshHUDSelection]; [self setNeedsLayout];
}
- (void)dealloc { [_lookTimer invalidate]; }
@end
