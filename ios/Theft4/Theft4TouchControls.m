// Touch stick math and swipe normalization adapted from XeniOS, copyright
// 2026 Ben Vanik, BSD-3-Clause; see bundled XeniOS-Touch-LICENSE.txt.
// BUCAZU MOBILE P32. Native UIKit control surface; guest input remains the
// existing Xbox-compatible touch bridge. No game memory addresses are guessed.
#import "Theft4TouchControls.h"
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include "theft4_touch_input.h"

typedef NS_ENUM(NSInteger, HUDMode) { HUDWalk, HUDCombat, HUDDrive, HUDFly, HUDPhone, HUDFull, HUDModeCount };
typedef NS_ENUM(NSInteger, HUDInput) { Move, Look, Back, Start, LB, RB, LT, RT, Y, X, B, A, Up, Down, Left, Right, L3, R3, HalfLT, HalfRT, InputCount };
typedef struct { uint16_t button; uint8_t trigger, strength; } HUDBinding;
static const HUDBinding bindings[InputCount] = {
    {0,0,0},{0,0,0},{0x20,0,0},{0x10,0,0},{0x100,0,0},{0x200,0,0},
    {0,1,255},{0,2,255},{0x8000,0,0},{0x4000,0,0},{0x2000,0,0},{0x1000,0,0},
    {1,0,0},{2,0,0},{4,0,0},{8,0,0},{0x40,0,0},{0x80,0,0},{0,1,128},{0,2,128}
};
static NSString *ModeName(NSInteger mode) {
    return @[@"WALK",@"COMBAT",@"DRIVE",@"FLIGHT",@"PHONE / MENU",@"FULL PAD"][mode];
}
static NSArray<NSString *> *RawNames(void) {
    return @[@"LEFT STICK",@"RIGHT STICK",@"BACK",@"START",@"LB",@"RB",@"LT",@"RT",@"Y",@"X",@"B",@"A",@"UP",@"DOWN",@"LEFT",@"RIGHT",@"L3",@"R3",@"HALF LT",@"HALF RT"];
}
static NSArray<NSString *> *ActionNames(HUDMode mode) {
    switch (mode) {
        case HUDWalk: return @[@"MOVE",@"LOOK",@"VIEW",@"PAUSE",@"INTERACT",@"COVER",@"AIM",@"FIRE",@"ENTER / CLIMB",@"JUMP",@"RELOAD",@"RUN",@"PHONE",@"RADAR / DOWN",@"PREV WEAPON",@"NEXT WEAPON",@"CROUCH",@"LOOK BACK",@"HALF AIM",@"HALF RT"];
        case HUDCombat: return @[@"MOVE",@"AIM CAMERA",@"VIEW",@"PAUSE",@"INTERACT",@"COVER",@"LOCK AIM",@"FIRE",@"ALT PUNCH / ENTER",@"KICK / JUMP",@"PUNCH / RELOAD",@"DODGE / RUN",@"PHONE",@"RADAR / DOWN",@"PREV WEAPON",@"NEXT WEAPON",@"CROUCH",@"ZOOM AIM",@"FREE AIM",@"HALF RT"];
        case HUDDrive: return @[@"STEER",@"LOOK",@"VIEW",@"PAUSE",@"FIRE",@"HANDBRAKE",@"BRAKE / REVERSE",@"GAS",@"EXIT",@"WEAPON / LIGHTS",@"CINEMATIC",@"HANDBRAKE",@"PHONE",@"RADAR / DOWN",@"PREV RADIO",@"NEXT RADIO",@"HORN",@"LOOK BACK",@"HALF BRAKE",@"HALF GAS"];
        case HUDFly: return @[@"FLIGHT STICK",@"LOOK",@"VIEW",@"PAUSE",@"YAW LEFT",@"YAW RIGHT",@"DESCEND",@"ASCEND",@"EXIT",@"FIRE / X",@"CINEMATIC",@"PHONE OK",@"PHONE / UP",@"RADAR / DOWN",@"PREV RADIO",@"NEXT RADIO",@"L3",@"LOOK BACK",@"HALF DOWN",@"HALF UP"];
        case HUDPhone: return @[@"NAVIGATE",@"RIGHT STICK",@"BACK / VIEW",@"PAUSE",@"LB",@"RB",@"LT",@"RT",@"Y",@"X",@"BACK / END",@"OK / ANSWER",@"UP / PHONE",@"DOWN",@"LEFT",@"RIGHT",@"L3",@"R3",@"HALF LT",@"HALF RT"];
        default: return RawNames();
    }
}
static NSArray<NSString *> *ActionIcons(HUDMode mode) {
    switch(mode) {
        case HUDWalk: case HUDCombat: return @[@"",@"",@"camera.rotate",@"pause.fill",@"hand.tap.fill",@"shield.lefthalf.filled",@"scope",@"burst.fill",@"car.fill",@"arrow.up.to.line",@"arrow.clockwise",@"figure.run",@"phone.fill",@"map.fill",@"chevron.left",@"chevron.right",@"figure.cooldown",@"eye.fill",@"scope",@"burst"];
        case HUDDrive: return @[@"",@"",@"camera.rotate",@"pause.fill",@"burst.fill",@"brake.signal",@"arrow.down",@"arrow.up",@"door.left.hand.open",@"headlight.high.beam.fill",@"film.fill",@"brake.signal",@"phone.fill",@"map.fill",@"backward.fill",@"forward.fill",@"speaker.wave.2.fill",@"eye.fill",@"arrow.down",@"arrow.up"];
        case HUDFly: return @[@"",@"",@"camera.rotate",@"pause.fill",@"arrow.counterclockwise",@"arrow.clockwise",@"arrow.down",@"arrow.up",@"door.left.hand.open",@"burst.fill",@"film.fill",@"checkmark",@"phone.fill",@"map.fill",@"backward.fill",@"forward.fill",@"l.circle",@"eye.fill",@"arrow.down",@"arrow.up"];
        case HUDPhone: return @[@"",@"",@"camera.rotate",@"pause.fill",@"l.rectangle.roundedbottom",@"r.rectangle.roundedbottom",@"l.rectangle.roundedbottom",@"r.rectangle.roundedbottom",@"y.circle",@"x.circle",@"phone.down.fill",@"checkmark",@"chevron.up",@"chevron.down",@"chevron.left",@"chevron.right",@"l.circle",@"r.circle",@"minus.circle",@"plus.circle"];
        default: return @[@"",@"",@"camera.rotate",@"pause.fill",@"l.rectangle.roundedbottom",@"r.rectangle.roundedbottom",@"l.rectangle.roundedbottom",@"r.rectangle.roundedbottom",@"y.circle",@"x.circle",@"b.circle",@"a.circle",@"chevron.up",@"chevron.down",@"chevron.left",@"chevron.right",@"l.circle",@"r.circle",@"minus.circle",@"plus.circle"];
    }
}
static CGFloat Clamp(CGFloat x, CGFloat low, CGFloat high) { return MAX(low,MIN(high,x)); }
static UIColor *Accent(void) { return [UIColor colorWithRed:.34 green:.95 blue:.89 alpha:1]; }
static UIColor *Dark(void) { return [UIColor colorWithRed:.035 green:.075 blue:.09 alpha:1]; }
static BOOL StickInput(NSInteger i) { return i==Move || i==Look; }
static BOOL SwipeMode(HUDMode mode) { return mode!=HUDPhone && mode!=HUDFull; }
static BOOL PedalInput(HUDMode mode, NSInteger i) {
    return (mode==HUDDrive || mode==HUDFly) && (i==LT || i==RT || i==HalfLT || i==HalfRT);
}
static BOOL LockedLook(HUDMode mode, NSInteger i) { return i==Look && mode!=HUDFull; }
static BOOL MajorInput(NSInteger i) { return i==LT || i==RT || i==A || i==X || i==Y || i==B; }
static NSArray<NSNumber *> *DefaultEntry(HUDMode mode, NSInteger i) {
    // Centers, sizes relative to short screen edge, independent opacity and visibility.
    static const CGFloat positions[InputCount][3] = {
        {.13,.76,.32},{.72,.70,.25},{.43,.08,.105},{.57,.08,.105},
        {.88,.23,.12},{.77,.50,.14},{.26,.36,.18},{.94,.53,.22},
        {.94,.22,.15},{.77,.76,.15},{.85,.36,.14},{.94,.85,.19},
        {.29,.09,.12},{.39,.09,.095},{.75,.09,.105},{.82,.09,.105},
        {.06,.43,.13},{.68,.88,.11},{.27,.15,.11},{.92,.25,.11}
    };
    CGFloat x=positions[i][0], y=positions[i][1], size=positions[i][2];
    BOOL visible=YES;
    if (mode==HUDWalk || mode==HUDCombat) {
        if(i==LB){x=.83;y=.64;size=.12;}
        if(i==B){x=.87;y=.40;size=.14;}
        if(i==Y){x=.94;y=.23;size=.15;}
        if(i==Look||i==HalfRT||i==Down||i==R3|| (i==HalfLT&&mode==HUDWalk))visible=NO;
        if(mode==HUDCombat && i==HalfLT){x=.27;y=.15;size=.12;}
    } else if (mode==HUDDrive || mode==HUDFly) {
        if(i==RT){x=.94;y=.81;size=.25;} if(i==LT){x=.81;y=.81;size=.22;}
        if(i==A){x=.73;y=.54;size=.14;} if(i==B){x=.78;y=.29;size=.12;} if(i==X){x=.86;y=.26;size=.13;}
        if(i==Y){x=.94;y=.24;size=.14;} if(i==RB){x=.91;y=.49;size=.15;} if(i==LB){x=.13;y=.36;size=.15;}
        if(i==R3){x=.74;y=.74;size=.10;} if(i==HalfLT){x=.64;y=.90;} if(i==HalfRT){x=.96;y=.56;}
        if(i==Look||i==HalfLT||i==HalfRT||i==Down||i==R3||i==A)visible=NO;
        if(mode==HUDFly){if(i==LB){x=.08;y=.34;}if(i==RB){x=.21;y=.34;}if(i==X){x=.89;y=.46;}}
    } else if(mode==HUDPhone) {
        if(i==Up){x=.16;y=.43;size=.13;} if(i==Down){x=.16;y=.79;size=.13;}
        if(i==Left){x=.075;y=.61;size=.13;} if(i==Right){x=.245;y=.61;size=.13;}
        if(i==A){x=.88;y=.73;size=.20;} if(i==B){x=.72;y=.73;size=.17;}
        if(i==X){x=.72;y=.44;} if(i==Y){x=.88;y=.44;}
        if(i==Move||i==Look||i==HalfLT||i==HalfRT||i==L3||i==R3||i==LT||i==RT||i==LB||i==RB)visible=NO;
    } else {
        // Full controller mode: a conventional twin-stick pad, including D-pad.
        static const CGFloat full[InputCount][3]={
          {.15,.65,.25},{.65,.79,.23},{.43,.085,.105},{.57,.085,.105},
          {.07,.30,.12},{.91,.30,.12},{.20,.25,.15},{.78,.25,.15},
          {.86,.43,.13},{.77,.59,.13},{.95,.59,.13},{.86,.75,.13},
          {.36,.43,.10},{.36,.72,.10},{.30,.575,.10},{.42,.575,.10},
          {.15,.94,.10},{.65,.49,.10},{.34,.24,.11},{.65,.24,.11}
        };
        x=full[i][0];y=full[i][1];size=full[i][2];
    }
    return @[@(x),@(y),@1.0,@(i==Move?.70:MajorInput(i)?.90:.72),@(visible),@(size)];
}

// New controls: an icon-led action disc, solid accent rim while held, and a
// separate two-ring joystick surface. SF Symbols use native vector rendering;
// the fallback is the exact pad identifier when a symbol is unavailable.
@interface BucazuHUDDisc : UIView
@property(nonatomic,strong) UIImageView *glyph;
@property(nonatomic,strong) UILabel *caption;
@property(nonatomic,strong) UIView *knob;
@property(nonatomic) BOOL stick, primary, pressed, selected, pedal, showCaption;
- (void)configure:(NSInteger)input mode:(HUDMode)mode;
- (void)updateVisual;
@end
@implementation BucazuHUDDisc
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])) {
        self.userInteractionEnabled=NO;
        self.layer.borderWidth=1.3;
        _glyph=[UIImageView new];_glyph.contentMode=UIViewContentModeScaleAspectFit;
        _glyph.tintColor=UIColor.whiteColor;[self addSubview:_glyph];
        _caption=[UILabel new];_caption.textColor=UIColor.whiteColor;
        _caption.textAlignment=NSTextAlignmentCenter;_caption.adjustsFontSizeToFitWidth=YES;
        _caption.minimumScaleFactor=.45;_caption.numberOfLines=2;[self addSubview:_caption];
        _knob=[UIView new];_knob.backgroundColor=[Accent() colorWithAlphaComponent:.54];
        _knob.layer.borderColor=[UIColor colorWithWhite:1 alpha:.85].CGColor;_knob.layer.borderWidth=1.5;
        [self addSubview:_knob];
    }
    return self;
}
- (void)configure:(NSInteger)i mode:(HUDMode)mode {
    self.stick=StickInput(i);self.primary=MajorInput(i);self.pedal=PedalInput(mode,i);
    self.caption.text=ActionNames(mode)[i];self.accessibilityLabel=self.caption.text;
    NSString *symbol=ActionIcons(mode)[i];
    self.glyph.image=symbol.length?[UIImage systemImageNamed:symbol]:nil;
    if(!self.glyph.image && !self.stick)self.caption.text=[NSString stringWithFormat:@"%@\n%@",RawNames()[i],ActionNames(mode)[i]];
    self.knob.hidden=!self.stick;self.glyph.hidden=self.stick||!self.glyph.image;
    [self updateVisual];[self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];CGFloat w=self.bounds.size.width,h=self.bounds.size.height,d=MIN(w,h);
    self.layer.cornerRadius=d*(self.pedal?.26:.5);
    self.caption.font=[UIFont systemFontOfSize:Clamp(d*.145,7,13) weight:UIFontWeightSemibold];
    if(self.stick) {
        self.caption.hidden=!self.showCaption;self.caption.frame=CGRectMake(0,h*.76,w,h*.22);
        CGFloat k=d*.37;self.knob.bounds=CGRectMake(0,0,k,k);self.knob.layer.cornerRadius=k/2;
        if(!self.pressed)self.knob.center=CGPointMake(w*.5,h*.5);
    } else if(self.glyph.hidden) {self.caption.hidden=NO;self.caption.frame=CGRectInset(self.bounds,4,4);}
    else if(self.showCaption||self.pedal) {self.caption.hidden=NO;self.glyph.frame=CGRectMake(w*.22,h*.13,w*.56,h*.49);self.caption.frame=CGRectMake(2,h*.64,w-4,h*.29);}
    else {self.caption.hidden=YES;self.glyph.frame=CGRectMake(w*.24,h*.24,w*.52,h*.52);}
}
- (void)updateVisual {
    self.backgroundColor=self.pressed?[Accent() colorWithAlphaComponent:.65]:[Dark() colorWithAlphaComponent:self.primary?.49:.28];
    self.layer.borderColor=(self.selected?Accent():self.pressed?Accent():[UIColor colorWithWhite:1 alpha:self.primary?.78:.52]).CGColor;
    self.layer.borderWidth=self.selected?2.8:self.pressed?2.0:1.2;
    self.glyph.tintColor=self.pressed?Dark():UIColor.whiteColor;self.caption.textColor=self.pressed?Dark():UIColor.whiteColor;
}
@end

@interface Theft4TouchControls () {
    NSMutableArray<BucazuHUDDisc *> *_discs;
    NSMapTable<UITouch *,NSNumber *> *_captures;
    NSMutableArray<NSMutableArray<NSNumber *> *> *_layout;
    HUDMode _mode;
    NSInteger _selection;
    UITouch *_editTouch;
    CGPoint _lookDelta;
    int16_t _lookX,_lookY;
    CFTimeInterval _lastTick;
    NSTimer *_timer;
    CGRect _lastBounds;
    UIEdgeInsets _lastInsets;
    UIButton *_modeButton,*_editButton;
    UIView *_editor;
    UILabel *_selectionTitle;
    UISlider *_size,*_opacity,*_sx,*_sy,*_deadzoneSlider;
    UISwitch *_visibility,*_invert;
    BOOL _editorLeft,_invertY;
    CGFloat _sensitivityX,_sensitivityY,_deadzone;
}
@end
@implementation Theft4TouchControls
- (instancetype)initWithFrame:(CGRect)frame {
    if((self=[super initWithFrame:frame])) {
        self.multipleTouchEnabled=YES;self.hidden=YES;self.accessibilityIdentifier=@"game.touchControls";
        _captures=[NSMapTable strongToStrongObjectsMapTable];_discs=[NSMutableArray new];
        NSInteger saved=[NSUserDefaults.standardUserDefaults integerForKey:@"BucazuHUD32.mobile.mode"];
        _mode=(HUDMode)Clamp(saved,0,HUDModeCount-1);_selection=Move;
        for(NSInteger i=0;i<InputCount;++i){BucazuHUDDisc *disc=[BucazuHUDDisc new];[_discs addObject:disc];[self addSubview:disc];}
        [self makeEditor];[self loadMode];
    }
    return self;
}
- (NSString *)profileKey {return [NSString stringWithFormat:@"BucazuHUD32.mobile.layout.%ld",(long)_mode];}
- (void)loadMode {
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    NSArray *saved=[d arrayForKey:[self profileKey]];_layout=[NSMutableArray new];
    for(NSInteger i=0;i<InputCount;++i) {
        NSMutableArray *entry=[DefaultEntry(_mode,i) mutableCopy];
        if(saved.count==InputCount && [saved[i] isKindOfClass:NSArray.class]) {
            NSArray *row=saved[i];BOOL valid=row.count==6;
            if(valid)for(id v in row)if(![v isKindOfClass:NSNumber.class]||!isfinite([v doubleValue])){valid=NO;break;}
            if(valid){entry[0]=@(Clamp([row[0] doubleValue],0,1));entry[1]=@(Clamp([row[1] doubleValue],0,1));entry[2]=@(Clamp([row[2] doubleValue],.55,1.9));entry[3]=@(Clamp([row[3] doubleValue],.15,1));entry[4]=@([row[4] boolValue]);}
        }
        if(LockedLook(_mode,i))entry[4]=@NO;
        [_layout addObject:entry];[_discs[i] configure:i mode:_mode];
    }
    NSArray *camera=[d arrayForKey:[[self profileKey] stringByAppendingString:@".camera"]];
    BOOL valid=camera.count==4;
    if(valid)for(id v in camera)if(![v isKindOfClass:NSNumber.class]||!isfinite([v doubleValue])){valid=NO;break;}
    _sensitivityX=valid?Clamp([camera[0] doubleValue],.25,4):1;
    _sensitivityY=valid?Clamp([camera[1] doubleValue],.25,4):1;
    _deadzone=valid?Clamp([camera[2] doubleValue],0,.40):.12;
    _invertY=valid?[camera[3] boolValue]:NO;
    [_modeButton setTitle:ModeName(_mode) forState:UIControlStateNormal];[self updateModeMenu];
    [self refreshEditor];[self setNeedsLayout];
}
- (void)saveMode {
    if(!_layout)return;
    NSUserDefaults *d=NSUserDefaults.standardUserDefaults;
    [d setObject:_layout forKey:[self profileKey]];[d setInteger:_mode forKey:@"BucazuHUD32.mobile.mode"];
    [d setObject:@[@(_sensitivityX),@(_sensitivityY),@(_deadzone),@(_invertY)] forKey:[[self profileKey] stringByAppendingString:@".camera"]];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if(!CGRectEqualToRect(_lastBounds,self.bounds)||!UIEdgeInsetsEqualToEdgeInsets(_lastInsets,self.safeAreaInsets)) {
        [self releaseAllTouches];_lastBounds=self.bounds;_lastInsets=self.safeAreaInsets;
    }
    CGRect area=UIEdgeInsetsInsetRect(self.bounds,self.safeAreaInsets);CGFloat w=area.size.width,h=area.size.height;
    if(w<=0||h<=0||!_layout)return;
    BOOL editing=!_editor.hidden;
    for(NSInteger i=0;i<InputCount;++i){NSArray *r=_layout[i];BucazuHUDDisc *disc=_discs[i];
        CGFloat size=MIN(MIN(w,h),MAX(28,MIN(w,h)*[r[5] doubleValue]*[r[2] doubleValue]));
        CGFloat bw=PedalInput(_mode,i)?size*.68:size,bh=size;
        CGFloat cx=Clamp([r[0] doubleValue]*w,bw/2,w-bw/2),cy=Clamp([r[1] doubleValue]*h,bh/2,h-bh/2);
        disc.frame=CGRectMake(area.origin.x+cx-bw/2,area.origin.y+cy-bh/2,bw,bh);
        BOOL visible=[r[4] boolValue];disc.hidden=LockedLook(_mode,i)||(!visible && !(editing && i==_selection));
        BOOL caption=editing||_mode==HUDFull||_mode==HUDPhone;
        if(disc.showCaption!=caption){disc.showCaption=caption;[disc setNeedsLayout];}
        disc.alpha=visible?[r[3] doubleValue]:.30;
        BOOL selected=editing&&i==_selection;if(disc.selected!=selected){disc.selected=selected;[disc updateVisual];}
    }
    _modeButton.frame=CGRectMake(area.origin.x+6,area.origin.y+6,118,30);
    _editButton.frame=CGRectMake(CGRectGetMaxX(area)-54,area.origin.y+6,48,30);
    CGFloat ew=MIN(270,w*.43);_editor.frame=CGRectMake(_editorLeft?area.origin.x+4:CGRectGetMaxX(area)-ew-4,area.origin.y+3,ew,MAX(1,h-6));
    [self bringSubviewToFront:_modeButton];[self bringSubviewToFront:_editButton];[self bringSubviewToFront:_editor];
}
- (void)setActive:(BOOL)active {
    if(_active==active)return;_active=active;self.hidden=!active;
    if(!active){[self saveMode];_editor.hidden=YES;_modeButton.hidden=NO;_editButton.hidden=NO;}
    [self releaseAllTouches];[_timer invalidate];_timer=nil;
    if(active){_lastTick=CACurrentMediaTime();__weak Theft4TouchControls *weakSelf=self;
        _timer=[NSTimer timerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *t){[weakSelf tick];}];
        [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];[self setNeedsLayout];}
}
- (void)releaseAllTouches {
    [_captures removeAllObjects];_editTouch=nil;_lookDelta=CGPointZero;_lookX=_lookY=0;
    theft4_touch_reset();
    for(BucazuHUDDisc *disc in _discs){if(disc.pressed){disc.pressed=NO;[disc updateVisual];}if(disc.stick)disc.knob.center=CGPointMake(CGRectGetMidX(disc.bounds),CGRectGetMidY(disc.bounds));}
}
- (NSInteger)hitControl:(CGPoint)p {
    if(!_editor.hidden&&!_discs[_selection].hidden&&CGRectContainsPoint(_discs[_selection].frame,p))return _selection;
    for(NSInteger i=InputCount-1;i>=0;--i)if(!_discs[i].hidden&&CGRectContainsPoint(_discs[i].frame,p))return i;
    return -1;
}
- (BOOL)hasCapture:(NSInteger)i {for(NSNumber *value in _captures.objectEnumerator)if(value.integerValue==i)return YES;return NO;}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if(!_active)return;
    if(!_editor.hidden){if(_editTouch)return;for(UITouch *t in touches){NSInteger i=[self hitControl:[t locationInView:self]];if(i>=0){_selection=i;_editTouch=t;[self refreshEditor];return;}}return;}
    for(UITouch *t in touches){NSInteger i=[self hitControl:[t locationInView:self]];
        // Blank right-hand gameplay surface is the camera, not a visible stick.
        if(i<0){CGRect area=UIEdgeInsetsInsetRect(self.bounds,self.safeAreaInsets);
            if(!SwipeMode(_mode)||[t locationInView:self].x<CGRectGetMinX(area)+area.size.width*.36)continue;}
        if((i<0||StickInput(i))&&[self hasCapture:i])continue;
        if((i<0&&[self hasCapture:Look])||(i==Look&&[self hasCapture:-1]))continue;
        if(i==Look){_lookDelta=CGPointZero;_lookX=_lookY=0;}
        [_captures setObject:@(i) forKey:t];}
    [self publishImmediate];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if(!_active)return;
    if(!_editor.hidden){if(_editTouch&&[touches containsObject:_editTouch]){CGRect area=UIEdgeInsetsInsetRect(self.bounds,self.safeAreaInsets);if(area.size.width<=0||area.size.height<=0)return;
        CGPoint p=[_editTouch locationInView:self],q=[_editTouch previousLocationInView:self];CGPoint center=_discs[_selection].center;
        _layout[_selection][0]=@(Clamp((center.x+p.x-q.x-area.origin.x)/area.size.width,0,1));
        _layout[_selection][1]=@(Clamp((center.y+p.y-q.y-area.origin.y)/area.size.height,0,1));
        [self setNeedsLayout];[self layoutIfNeeded];}return;}
    for(UITouch *t in touches){NSNumber *n=[_captures objectForKey:t];if(n&&n.integerValue<0){CGPoint p=[t locationInView:self],q=[t previousLocationInView:self];_lookDelta.x+=p.x-q.x;_lookDelta.y+=p.y-q.y;}}
    [self publishImmediate];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if(!_editor.hidden){if(_editTouch&&[touches containsObject:_editTouch]){_editTouch=nil;[self saveMode];}return;}
    for(UITouch *t in touches){NSNumber *n=[_captures objectForKey:t];if(n&&n.integerValue<0){_lookDelta=CGPointZero;_lookX=_lookY=0;}[_captures removeObjectForKey:t];}
    if(_active)[self publishImmediate];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {[self touchesEnded:touches withEvent:event];}
- (theft4_touch_pad)buttonState {
    theft4_touch_pad pad={0};uint32_t pressed=0;
    for(UITouch *t in _captures){NSInteger i=[[_captures objectForKey:t] integerValue];if(i<0||i>=InputCount)continue;
        BucazuHUDDisc *disc=_discs[i];if(disc.hidden)continue;CGPoint p=[t locationInView:self];
        if(StickInput(i)) {
            CGFloat radius=MAX(1,disc.bounds.size.width*.46),x=(p.x-disc.center.x)/radius,y=(disc.center.y-p.y)/radius;
            CGFloat mag=hypot(x,y),strength=Clamp((mag-_deadzone)/(1-_deadzone),0,1);
            if(mag>0){x=x/mag*strength;y=y/mag*strength;}else{x=y=0;}
            if(i==Move){pad.lx=(int16_t)lround(x*32767);pad.ly=(int16_t)lround(y*32767);}
            else {pad.rx=(int16_t)lround(Clamp(x*_sensitivityX,-1,1)*32767);pad.ry=(int16_t)lround(Clamp(y*_sensitivityY*(_invertY?-1:1),-1,1)*32767);}
            disc.knob.center=CGPointMake(CGRectGetMidX(disc.bounds)+x*radius*.65,CGRectGetMidY(disc.bounds)-y*radius*.65);pressed|=1u<<i;
        }else if(CGRectContainsPoint(CGRectInset(disc.frame,-12,-12),p)){
            HUDBinding b=bindings[i];pad.buttons|=b.button;
            if(b.trigger==1)pad.left_trigger=MAX(pad.left_trigger,b.strength);
            if(b.trigger==2)pad.right_trigger=MAX(pad.right_trigger,b.strength);
            pressed|=1u<<i;
        }
    }
    for(NSInteger i=0;i<InputCount;++i){BucazuHUDDisc *disc=_discs[i];BOOL held=(pressed&(1u<<i))!=0;
        if(disc.pressed!=held){disc.pressed=held;[disc updateVisual];if(!held&&disc.stick)disc.knob.center=CGPointMake(CGRectGetMidX(disc.bounds),CGRectGetMidY(disc.bounds));}}
    return pad;
}
- (void)publishImmediate {
    theft4_touch_pad pad=[self buttonState];if(![self hasCapture:Look]){pad.rx=_lookX;pad.ry=_lookY;}theft4_touch_store(pad);
}
- (void)tick {
    if(!_active||!_editor.hidden)return;
    // Do not take the bridge mutex at 60 Hz while no input is active.
    CFTimeInterval now=CACurrentMediaTime();double elapsed=MAX(1.0/240,now-_lastTick);_lastTick=now;
    if(![self hasCapture:-1]&&_lookX==0&&_lookY==0)return;
    theft4_touch_pad pad=[self buttonState];double scale=1.0/(18*elapsed*60);
    if(![self hasCapture:Look]){_lookX=(int16_t)lround(Clamp(_lookDelta.x*scale*_sensitivityX,-1,1)*32767);
        _lookY=(int16_t)lround(Clamp(-_lookDelta.y*scale*_sensitivityY*(_invertY?-1:1),-1,1)*32767);pad.rx=_lookX;pad.ry=_lookY;}
    else {_lookX=_lookY=0;}
    _lookDelta=CGPointZero;theft4_touch_store(pad);
}
- (UIButton *)action:(NSString *)title selector:(SEL)selector {
    UIButton *b=[UIButton buttonWithType:UIButtonTypeSystem];[b setTitle:title forState:UIControlStateNormal];[b setTitleColor:Accent() forState:UIControlStateNormal];
    b.titleLabel.font=[UIFont systemFontOfSize:11 weight:UIFontWeightBold];b.backgroundColor=[Dark() colorWithAlphaComponent:.86];b.layer.cornerRadius=9;b.layer.borderWidth=1;b.layer.borderColor=[Accent() colorWithAlphaComponent:.44].CGColor;
    [b addTarget:self action:selector forControlEvents:UIControlEventTouchUpInside];return b;
}
- (UILabel *)text:(NSString *)value {UILabel *l=[UILabel new];l.text=value;l.textColor=UIColor.whiteColor;l.numberOfLines=0;l.font=[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];return l;}
- (UISlider *)slider:(NSString *)label low:(float)low high:(float)high stack:(UIStackView *)stack {
    [stack addArrangedSubview:[self text:label]];UISlider *s=[UISlider new];s.minimumValue=low;s.maximumValue=high;s.minimumTrackTintColor=Accent();s.accessibilityLabel=label;
    [s addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];[stack addArrangedSubview:s];return s;
}
- (UIStackView *)row:(NSArray<UIView *> *)items {UIStackView *r=[[UIStackView alloc]initWithArrangedSubviews:items];r.spacing=5;r.distribution=UIStackViewDistributionFillEqually;return r;}
- (void)makeEditor {
    _modeButton=[self action:@"WALK" selector:@selector(nextMode)];_modeButton.accessibilityLabel=@"Switch gameplay control profile";[self addSubview:_modeButton];
    _editButton=[self action:@"HUD" selector:@selector(openEditor)];[self addSubview:_editButton];
    _editor=[UIView new];_editor.backgroundColor=[Dark() colorWithAlphaComponent:.98];_editor.layer.cornerRadius=14;_editor.clipsToBounds=YES;_editor.hidden=YES;[self addSubview:_editor];
    UIScrollView *scroll=[UIScrollView new];scroll.translatesAutoresizingMaskIntoConstraints=NO;[_editor addSubview:scroll];
    UIStackView *stack=[UIStackView new];stack.axis=UILayoutConstraintAxisVertical;stack.spacing=6;stack.translatesAutoresizingMaskIntoConstraints=NO;[scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[[scroll.leadingAnchor constraintEqualToAnchor:_editor.leadingAnchor],[scroll.trailingAnchor constraintEqualToAnchor:_editor.trailingAnchor],[scroll.topAnchor constraintEqualToAnchor:_editor.topAnchor],[scroll.bottomAnchor constraintEqualToAnchor:_editor.bottomAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:10],[stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-10],[stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:10],[stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-10],[stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-20]]];
    [stack addArrangedSubview:[self text:@"BUCAZU / CONTROL LAB"]];
    UIStackView *top=[self row:@[[self action:@"DONE" selector:@selector(closeEditor)],[self action:@"SWAP" selector:@selector(swapEditor)]]];[top.heightAnchor constraintEqualToConstant:34].active=YES;[stack addArrangedSubview:top];
    for(NSInteger i=0;i<HUDModeCount;i+=2){UIButton *a=[self action:ModeName(i) selector:@selector(selectMode:)];a.tag=i;UIButton *b=[self action:ModeName(i+1) selector:@selector(selectMode:)];b.tag=i+1;UIStackView *r=[self row:@[a,b]];[r.heightAnchor constraintEqualToConstant:30].active=YES;[stack addArrangedSubview:r];}
    [stack addArrangedSubview:[self text:@"Tap / drag a button, or browse all controls below."]];
    _selectionTitle=[self text:@""];[stack addArrangedSubview:_selectionTitle];
    UIStackView *choose=[self row:@[[self action:@"PREV" selector:@selector(previousControl)],[self action:@"NEXT" selector:@selector(nextControl)]]];[choose.heightAnchor constraintEqualToConstant:30].active=YES;[stack addArrangedSubview:choose];
    _visibility=[UISwitch new];[_visibility addTarget:self action:@selector(toggleVisibility:) forControlEvents:UIControlEventValueChanged];[stack addArrangedSubview:[self row:@[[self text:@"Show control"],_visibility]]];
    _size=[self slider:@"Button size" low:.55 high:1.9 stack:stack];_opacity=[self slider:@"Opacity" low:.15 high:1 stack:stack];
    _sx=[self slider:@"Horizontal camera" low:.25 high:4 stack:stack];_sy=[self slider:@"Vertical camera" low:.25 high:4 stack:stack];_deadzoneSlider=[self slider:@"Stick dead zone" low:0 high:.4 stack:stack];
    _invert=[UISwitch new];[_invert addTarget:self action:@selector(toggleInvert:) forControlEvents:UIControlEventValueChanged];[stack addArrangedSubview:[self row:@[[self text:@"Invert Y"],_invert]]];
    UIButton *reset=[self action:@"RESET PROFILE" selector:@selector(resetProfile)];[reset.heightAnchor constraintEqualToConstant:34].active=YES;[stack addArrangedSubview:reset];
    [stack addArrangedSubview:[self text:@"Swipe on empty right-hand space to look. RIGHT STICK is exclusive to FULL PAD. Modes are manual."]];
}
- (void)refreshEditor {
    if(!_layout||_layout.count!=InputCount)return;
    _selectionTitle.text=[NSString stringWithFormat:@"%@  /  %@",ActionNames(_mode)[_selection],RawNames()[_selection]];
    _size.value=[_layout[_selection][2] floatValue];_opacity.value=[_layout[_selection][3] floatValue];_visibility.on=[_layout[_selection][4] boolValue];
    BOOL locked=LockedLook(_mode,_selection);_visibility.enabled=!locked;_size.enabled=!locked;_opacity.enabled=!locked;
    if(locked)_selectionTitle.text=@"RIGHT STICK / FULL PAD ONLY";
    _sx.value=_sensitivityX;_sy.value=_sensitivityY;_deadzoneSlider.value=_deadzone;_invert.on=_invertY;[self setNeedsLayout];
}
- (void)changeMode:(HUDMode)mode {if(mode<0||mode>=HUDModeCount||mode==_mode)return;[self saveMode];[self releaseAllTouches];_mode=mode;[self loadMode];[self saveMode];}
- (void)nextMode {[self changeMode:(HUDMode)((_mode+1)%HUDModeCount)];}
- (void)updateModeMenu {
    if (@available(iOS 14.0, *)) {
        NSMutableArray<UIAction *> *actions=[NSMutableArray new];
        __weak Theft4TouchControls *weakSelf=self;
        for(NSInteger i=0;i<HUDModeCount;++i){HUDMode mode=(HUDMode)i;
            UIAction *action=[UIAction actionWithTitle:ModeName(mode) image:nil identifier:nil handler:^(UIAction *item){[weakSelf changeMode:mode];}];
            action.state=mode==_mode?UIMenuElementStateOn:UIMenuElementStateOff;[actions addObject:action];
        }
        _modeButton.menu=[UIMenu menuWithTitle:@"Control profile" children:actions];_modeButton.showsMenuAsPrimaryAction=YES;
    }
}
- (void)selectMode:(UIButton *)b {[self changeMode:(HUDMode)b.tag];}
- (void)previousControl {_selection=(_selection+InputCount-1)%InputCount;[self refreshEditor];}
- (void)nextControl {_selection=(_selection+1)%InputCount;[self refreshEditor];}
- (void)openEditor {if(!_active||!_editor.hidden)return;[self releaseAllTouches];_editor.hidden=NO;_modeButton.hidden=YES;_editButton.hidden=YES;[self refreshEditor];}
- (void)closeEditor {[self saveMode];[self releaseAllTouches];_editor.hidden=YES;_modeButton.hidden=NO;_editButton.hidden=NO;_lastTick=CACurrentMediaTime();[self refreshEditor];}
- (void)swapEditor {_editorLeft=!_editorLeft;[self setNeedsLayout];}
- (void)sliderChanged:(UISlider *)s {if(s==_size)_layout[_selection][2]=@(s.value);else if(s==_opacity)_layout[_selection][3]=@(s.value);else if(s==_sx)_sensitivityX=s.value;else if(s==_sy)_sensitivityY=s.value;else if(s==_deadzoneSlider)_deadzone=s.value;[self setNeedsLayout];}
- (void)toggleVisibility:(UISwitch *)s {if(LockedLook(_mode,_selection)){s.on=NO;return;}_layout[_selection][4]=@(s.on);[self setNeedsLayout];}
- (void)toggleInvert:(UISwitch *)s {_invertY=s.on;}
- (void)resetProfile {NSUserDefaults *d=NSUserDefaults.standardUserDefaults;[d removeObjectForKey:[self profileKey]];[d removeObjectForKey:[[self profileKey] stringByAppendingString:@".camera"]];[self releaseAllTouches];[self loadMode];}
- (void)dealloc {[_timer invalidate];}
@end
