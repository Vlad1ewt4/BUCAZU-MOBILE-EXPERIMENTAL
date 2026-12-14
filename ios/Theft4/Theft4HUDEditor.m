#import "Theft4HUDEditor.h"
#import <QuartzCore/QuartzCore.h>

@implementation Theft4HUDEditor {
    Theft4HUDSettings *_settings;
    void (^_completion)(Theft4HUDSettings *);
    Theft4HUDContext _context;
    Theft4TouchControl _selected;
    CGSize _sceneSize;
    UIView *_canvas;
    NSArray<UIButton *> *_buttons;
    UIScrollView *_inspector;
    UISegmentedControl *_contexts;
    UISegmentedControl *_controlSet;
    UISlider *_size, *_camera, *_movement, *_opacity;
    UILabel *_sizeLabel, *_cameraLabel, *_movementLabel, *_opacityLabel, *_notice, *_title;
    UIButton *_cancel, *_apply;
    UIColor *_accent;
    BOOL _expanded;
}

- (instancetype)initWithSettings:(Theft4HUDSettings *)settings context:(Theft4HUDContext)context
                       completion:(void (^)(Theft4HUDSettings *))completion {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _settings = [settings copy];
        _context = context;
        _selected = Theft4TouchA;
        _completion = [completion copy];
    }
    return self;
}

static UILabel *HUDLabel(CGFloat size, UIFontWeight weight) {
    UILabel *label = [UILabel new];
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = UIColor.whiteColor;
    return label;
}

static NSInteger ObscuredControl(Theft4TouchLayout layout) {
    for (NSInteger i = 0; i < Theft4TouchControlCount; ++i) {
        const Theft4TouchRect a = layout.controls[i];
        for (NSInteger j = 0; j < Theft4TouchControlCount; ++j) {
            if (i == j) continue;
            const Theft4TouchRect b = layout.controls[j];
            if (b.x <= a.x && b.y <= a.y && b.x + b.width >= a.x + a.width &&
                b.y + b.height >= a.y + a.height) return i;
        }
    }
    return -1;
}

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action accent:(BOOL)accent {
    UIButtonConfiguration *configuration = accent ? [UIButtonConfiguration filledButtonConfiguration] :
        [UIButtonConfiguration tintedButtonConfiguration];
    configuration.title = title;
    configuration.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    configuration.baseBackgroundColor = accent ? _accent : UIColor.systemGrayColor;
    configuration.baseForegroundColor = accent ? UIColor.blackColor : UIColor.whiteColor;
    UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UISlider *)sliderFrom:(float)minimum to:(float)maximum title:(NSString *)title {
    UISlider *slider = [UISlider new];
    slider.minimumValue = minimum;
    slider.maximumValue = maximum;
    slider.minimumTrackTintColor = _accent;
    slider.accessibilityLabel = title;
    [slider addTarget:self action:@selector(changeSlider:) forControlEvents:UIControlEventValueChanged];
    return slider;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor colorWithRed:.045 green:.065 blue:.085 alpha:1];
    self.view.accessibilityViewIsModal = YES;
    _accent = [UIColor colorWithRed:.31 green:.89 blue:.87 alpha:1];
    _title = HUDLabel(21, UIFontWeightBold);
    _title.text = @"HUD Layout";
    _cancel = [self buttonWithTitle:@"Cancel" action:@selector(cancel) accent:NO];
    _apply = [self buttonWithTitle:@"Apply" action:@selector(apply) accent:YES];
    for (UIView *view in @[_title, _cancel, _apply]) [self.view addSubview:view];

    _canvas = [UIView new];
    _canvas.backgroundColor = [UIColor colorWithRed:.085 green:.125 blue:.15 alpha:1];
    _canvas.layer.cornerRadius = 12;
    _canvas.layer.borderWidth = 1;
    _canvas.layer.borderColor = [UIColor colorWithWhite:1 alpha:.22].CGColor;
    [self.view addSubview:_canvas];
    NSMutableArray *buttons = [NSMutableArray arrayWithCapacity:Theft4TouchControlCount];
    for (NSUInteger i = 0; i < Theft4TouchControlCount; ++i) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = i;
        button.titleLabel.numberOfLines = 2;
        button.titleLabel.textAlignment = NSTextAlignmentCenter;
        button.layer.borderWidth = 1;
        [button addTarget:self action:@selector(selectButton:) forControlEvents:UIControlEventTouchUpInside];
        [button addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragButton:)]];
        [_canvas addSubview:button];
        [buttons addObject:button];
    }
    _buttons = [buttons copy];

    _contexts = [[UISegmentedControl alloc] initWithItems:@[@"Foot", @"Vehicle", @"Phone", @"Menu"]];
    _contexts.accessibilityLabel = @"HUD profile";
    [_contexts addTarget:self action:@selector(changeContext) forControlEvents:UIControlEventValueChanged];
    _contexts.selectedSegmentIndex = _context;
    _controlSet = [[UISegmentedControl alloc] initWithItems:@[@"Main controls", @"All controls"]];
    _controlSet.accessibilityLabel = @"Controls shown in preview";
    _controlSet.selectedSegmentIndex = 0;
    [_controlSet addTarget:self action:@selector(changeControlSet) forControlEvents:UIControlEventValueChanged];
    _size = [self sliderFrom:.75 to:1.65 title:@"Button size"];
    _camera = [self sliderFrom:.4 to:2.4 title:@"Camera sensitivity"];
    _movement = [self sliderFrom:.5 to:2 title:@"Stick sensitivity"];
    _opacity = [self sliderFrom:.35 to:1 title:@"Opacity"];
    _sizeLabel = HUDLabel(13, UIFontWeightSemibold);
    _cameraLabel = HUDLabel(13, UIFontWeightSemibold);
    _movementLabel = HUDLabel(13, UIFontWeightSemibold);
    _opacityLabel = HUDLabel(13, UIFontWeightSemibold);
    _notice = HUDLabel(12, UIFontWeightMedium);
    _notice.textColor = UIColor.secondaryLabelColor;
    _notice.numberOfLines = 0;
    UIButton *reset = [self buttonWithTitle:@"Reset this profile" action:@selector(reset) accent:NO];

    _inspector = [UIScrollView new];
    _inspector.alwaysBounceVertical = YES;
    [self.view addSubview:_inspector];
    UIStackView *rows = [[UIStackView alloc] initWithArrangedSubviews:@[
        _contexts, _controlSet, _notice, _sizeLabel, _size, _cameraLabel, _camera, _movementLabel, _movement,
        _opacityLabel, _opacity, reset]];
    rows.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 4;
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    [_inspector addSubview:rows];
    [NSLayoutConstraint activateConstraints:@[
        [rows.topAnchor constraintEqualToAnchor:_inspector.contentLayoutGuide.topAnchor],
        [rows.bottomAnchor constraintEqualToAnchor:_inspector.contentLayoutGuide.bottomAnchor constant:-8],
        [rows.leadingAnchor constraintEqualToAnchor:_inspector.contentLayoutGuide.leadingAnchor],
        [rows.trailingAnchor constraintEqualToAnchor:_inspector.contentLayoutGuide.trailingAnchor],
        [rows.widthAnchor constraintEqualToAnchor:_inspector.frameLayoutGuide.widthAnchor constant:-8],
        [reset.heightAnchor constraintGreaterThanOrEqualToConstant:38],
    ]];
    [self updateInspector];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
    _sceneSize = safe.size;
    CGRect box = CGRectInset(safe, 10, 8);
    const CGFloat width = CGRectGetWidth(box), height = CGRectGetHeight(box);
    if (width < 1 || height < 1) return;
    const CGFloat x = CGRectGetMinX(box), y = CGRectGetMinY(box);
    _cancel.frame = CGRectMake(x, y, 78, 40);
    _title.frame = CGRectMake(x + 92, y, MAX(1, width - 180), 40);
    _apply.frame = CGRectMake(x + width - 72, y, 72, 40);
    CGRect canvasArea;
    if (width >= 520) {
        const CGFloat panel = MIN(235, MAX(195, width * .32));
        _inspector.frame = CGRectMake(x + width - panel, y + 50, panel, MAX(1, height - 50));
        canvasArea = CGRectMake(x, y + 50, width - panel - 12, MAX(1, height - 50));
    } else {
        const CGFloat previewHeight = MAX(1, height * .43);
        canvasArea = CGRectMake(x, y + 50, width, previewHeight);
        _inspector.frame = CGRectMake(x, y + 60 + previewHeight, width, MAX(1, height - previewHeight - 60));
    }
    const CGFloat scale = MIN(CGRectGetWidth(canvasArea) / _sceneSize.width,
                              CGRectGetHeight(canvasArea) / _sceneSize.height);
    const CGSize size = CGSizeMake(_sceneSize.width * scale, _sceneSize.height * scale);
    _canvas.frame = CGRectMake(CGRectGetMidX(canvasArea) - size.width * .5,
                               CGRectGetMidY(canvasArea) - size.height * .5, size.width, size.height);
    [self updateCanvas];
}

- (void)updateCanvas {
    if (_sceneSize.width <= 0 || _sceneSize.height <= 0) return;
    const Theft4HUDProfile profile = [_settings profileForContext:_context];
    const Theft4TouchLayout layout = theft4_hud_layout(_sceneSize.width, _sceneSize.height, _context, &profile);
    const uint32_t visible = theft4_hud_visible(layout, _expanded);
    const CGFloat scale = CGRectGetWidth(_canvas.bounds) / _sceneSize.width;
    for (NSUInteger i = 0; i < _buttons.count; ++i) {
        const Theft4TouchRect rect = layout.controls[i];
        UIButton *button = _buttons[i];
        button.hidden = !(visible & theft4_hud_bit((Theft4TouchControl)i));
        if (button.hidden) continue;
        const BOOL selected = i == (NSUInteger)_selected;
        button.frame = CGRectMake(rect.x * scale, rect.y * scale, rect.width * scale, rect.height * scale);
        Theft4HUDConfigureControl(button, _context, (Theft4TouchControl)i, _expanded);
        Theft4HUDPaintControl(button, _context, (Theft4TouchControl)i, selected);
        button.alpha = selected ? 1 : profile.opacity;
    }
    [_canvas bringSubviewToFront:_buttons[_selected]];
}

- (void)updateInspector {
    const Theft4HUDProfile profile = [_settings profileForContext:_context];
    _size.value = profile.controls[_selected].scale;
    _camera.value = profile.camera;
    _movement.value = profile.movement;
    _opacity.value = profile.opacity;
    NSString *name = [Theft4HUDControlTitle(_context, _selected) stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    _sizeLabel.text = [NSString stringWithFormat:@"%@ size · %.0f%%", name, _size.value * 100];
    _cameraLabel.text = [NSString stringWithFormat:@"Camera · %.2f×", _camera.value];
    _movementLabel.text = [NSString stringWithFormat:@"Stick · %.2f×", _movement.value];
    _opacityLabel.text = [NSString stringWithFormat:@"Opacity · %.0f%%", _opacity.value * 100];
    _notice.text = @"Drag to move a button. Tap to change its size.";
}

- (void)selectButton:(UIButton *)button {
    _selected = (Theft4TouchControl)button.tag;
    [self updateInspector];
    [self updateCanvas];
}

- (void)dragButton:(UIPanGestureRecognizer *)gesture {
    UIButton *button = (UIButton *)gesture.view;
    if (gesture.state == UIGestureRecognizerStateBegan) [self selectButton:button];
    if (gesture.state != UIGestureRecognizerStateBegan && gesture.state != UIGestureRecognizerStateChanged) return;
    const CGSize bounds = _canvas.bounds.size;
    if (bounds.width <= 0 || bounds.height <= 0) return;
    const CGPoint delta = [gesture translationInView:_canvas];
    Theft4HUDProfile profile = [_settings profileForContext:_context];
    Theft4HUDPlacement *placement = &profile.controls[button.tag];
    placement->positioned = YES;
    placement->x = theft4_hud_limit((button.center.x + delta.x) / bounds.width, 0, 1, .5);
    placement->y = theft4_hud_limit((button.center.y + delta.y) / bounds.height, 0, 1, .5);
    [_settings setProfile:profile forContext:_context];
    [gesture setTranslation:CGPointZero inView:_canvas];
    [self updateCanvas];
}

- (void)changeContext {
    _context = (Theft4HUDContext)_contexts.selectedSegmentIndex;
    [self changeControlSet];
}

- (void)changeControlSet {
    _expanded = _controlSet.selectedSegmentIndex == 1;
    const Theft4HUDProfile profile = [_settings profileForContext:_context];
    const uint32_t visible = theft4_hud_visible(
        theft4_hud_layout(_sceneSize.width, _sceneSize.height, _context, &profile), _expanded);
    if (visible && !(visible & theft4_hud_bit(_selected))) _selected = (Theft4TouchControl)__builtin_ctz(visible);
    [self updateInspector];
    [self updateCanvas];
}

- (void)changeSlider:(UISlider *)slider {
    Theft4HUDProfile profile = [_settings profileForContext:_context];
    if (slider == _size) profile.controls[_selected].scale = slider.value;
    else if (slider == _camera) profile.camera = slider.value;
    else if (slider == _movement) profile.movement = slider.value;
    else if (slider == _opacity) profile.opacity = slider.value;
    [_settings setProfile:profile forContext:_context];
    [self updateInspector];
    [self updateCanvas];
}

- (void)reset {
    [_settings resetProfile:_context];
    [self updateInspector];
    [self updateCanvas];
}

- (void)cancel { if (_completion) _completion(nil); }

- (void)apply {
    if (_sceneSize.width <= 0 || _sceneSize.height <= 0) return;
    for (int i = 0; i < Theft4HUDContextCount; ++i) {
        const Theft4HUDContext context = (Theft4HUDContext)i;
        const Theft4HUDProfile profile = [_settings profileForContext:context];
        const Theft4TouchLayout layout = theft4_hud_layout(_sceneSize.width, _sceneSize.height, context, &profile);
        const NSInteger obscured = ObscuredControl(layout);
        if (obscured >= 0) {
            _contexts.selectedSegmentIndex = context;
            _controlSet.selectedSegmentIndex = 1;
            _selected = (Theft4TouchControl)obscured;
            [self changeContext];
            _notice.text = @"Move the selected button away from the control covering it.";
            return;
        }
    }
    [_settings saveSettings];
    if (_completion) _completion(_settings);
}
@end
