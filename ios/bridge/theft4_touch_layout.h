#pragma once

#include <math.h>
#include "theft4_touch_input.h"

typedef enum {
    Theft4TouchMove,
    Theft4TouchBack,
    Theft4TouchStart,
    Theft4TouchLB,
    Theft4TouchRB,
    Theft4TouchLT,
    Theft4TouchY,
    Theft4TouchX,
    Theft4TouchB,
    Theft4TouchA,
    Theft4TouchRT,
    Theft4TouchUp,
    Theft4TouchDown,
    Theft4TouchLeft,
    Theft4TouchRight,
    Theft4TouchL3,
    Theft4TouchR3,
    Theft4TouchMore,
    Theft4TouchSettings,
    Theft4TouchControlCount,
} Theft4TouchControl;

typedef struct { double x, y, width, height; } Theft4TouchRect;
typedef struct {
    Theft4TouchRect controls[Theft4TouchControlCount];
    Theft4TouchRect stickOrigins;
    Theft4TouchRect movementArea;
    uint32_t primary;
} Theft4TouchLayout;

typedef struct {
    double x, y, scale;
    bool positioned;
} Theft4HUDPlacement;

typedef struct {
    Theft4HUDPlacement controls[Theft4TouchControlCount];
    double camera, movement, opacity;
} Theft4HUDProfile;

static inline double theft4_hud_limit(double value, double minimum, double maximum, double fallback) {
    return isfinite(value) ? fmax(minimum, fmin(value, maximum)) : fallback;
}

static inline Theft4HUDProfile theft4_hud_default_profile(void) {
    Theft4HUDProfile profile = {0};
    profile.camera = profile.movement = profile.opacity = 1;
    for (int i = 0; i < Theft4TouchControlCount; ++i) profile.controls[i].scale = 1;
    return profile;
}

static inline Theft4TouchRect theft4_touch_centered_box(double x, double y, double width, double height) {
    Theft4TouchRect rect = {x - width * .5, y - height * .5, width, height};
    return rect;
}

static inline uint32_t theft4_hud_bit(Theft4TouchControl control) {
    return UINT32_C(1) << control;
}

static inline uint32_t theft4_hud_visible(Theft4TouchLayout layout, bool expanded) {
    return expanded ? (UINT32_C(1) << Theft4TouchControlCount) - 1 : layout.primary;
}

static inline void theft4_hud_place(Theft4TouchLayout* layout, Theft4TouchControl control,
                                   double x, double y, double width, double height) {
    layout->controls[control] = theft4_touch_centered_box(x, y, width, height);
    layout->primary |= theft4_hud_bit(control);
}

static inline Theft4TouchLayout theft4_hud_layout(double width, double height, Theft4HUDContext context,
                                                  const Theft4HUDProfile* profile) {
    Theft4TouchLayout result = {0};
    if (width <= 0 || height <= 0) return result;
    const double unit = fmin(56, fmin(width / 10, height / 6.7));
    const double right = width - .79 * unit;
    const double bottom = height - .80 * unit;
    const double gap = 1.18 * unit;
    const double nav = .63 * unit;
    theft4_hud_place(&result, Theft4TouchStart, right, nav, .86 * unit, .80 * unit);
    theft4_hud_place(&result, Theft4TouchMore, right - gap, nav, .86 * unit, .80 * unit);

    if (context == Theft4HUDPhone || context == Theft4HUDMenu) {
        const double x = 2.05 * unit, y = bottom - 1.23 * unit;
        theft4_hud_place(&result, Theft4TouchUp, x, y - gap, unit, unit);
        theft4_hud_place(&result, Theft4TouchDown, x, y + gap, unit, unit);
        theft4_hud_place(&result, Theft4TouchLeft, x - gap, y, unit, unit);
        theft4_hud_place(&result, Theft4TouchRight, x + gap, y, unit, unit);
        theft4_hud_place(&result, Theft4TouchA, right - 1.65 * unit, bottom, 1.55 * unit, unit);
        theft4_hud_place(&result, Theft4TouchB, right, bottom, 1.22 * unit, unit);
        if (context == Theft4HUDMenu) {
            theft4_hud_place(&result, Theft4TouchLB, .79 * unit, nav, unit, .80 * unit);
            theft4_hud_place(&result, Theft4TouchRB, 2.01 * unit, nav, unit, .80 * unit);
        }
    } else {
        theft4_hud_place(&result, Theft4TouchMove, 1.63 * unit, height - 1.40 * unit, 1.9 * unit, 1.9 * unit);
        theft4_hud_place(&result, Theft4TouchUp, .79 * unit, nav, .86 * unit, .80 * unit);
        if (context == Theft4HUDVehicle) {
            theft4_hud_place(&result, Theft4TouchRT, right, bottom, 1.15 * unit, 1.22 * unit);
            theft4_hud_place(&result, Theft4TouchLT, right - 1.22 * unit, bottom, 1.03 * unit, 1.22 * unit);
            theft4_hud_place(&result, Theft4TouchY, right, bottom - 1.41 * unit, unit, unit);
            theft4_hud_place(&result, Theft4TouchRB, right - 1.22 * unit, bottom - 1.41 * unit, unit, unit);
            theft4_hud_place(&result, Theft4TouchL3, .83 * unit, height - 2.99 * unit, .96 * unit, .96 * unit);
        } else {
            theft4_hud_place(&result, Theft4TouchRT, right, bottom - 1.35 * unit, 1.22 * unit, 1.22 * unit);
            theft4_hud_place(&result, Theft4TouchLT, .83 * unit, height - 2.99 * unit, unit, unit);
            theft4_hud_place(&result, Theft4TouchX, right, bottom, unit, unit);
            theft4_hud_place(&result, Theft4TouchA, right - gap, bottom, unit, unit);
            theft4_hud_place(&result, Theft4TouchB, right - 1.22 * unit, bottom - 1.35 * unit, unit, unit);
            theft4_hud_place(&result, Theft4TouchRB, right - 2.35 * unit, bottom - 1.35 * unit, unit, unit);
            theft4_hud_place(&result, Theft4TouchY, right, bottom - 2.66 * unit, unit, unit);
        }
    }

    // Place the additional controls on a separate strip. Opening it leaves
    // the movement and primary actions exactly where the player expects them.
    result.controls[Theft4TouchSettings] = theft4_touch_centered_box(right - 2 * gap, nav, .86 * unit, .80 * unit);
    int extras = 0;
    for (int i = 0; i < Theft4TouchMore; ++i) {
        if (result.primary & theft4_hud_bit((Theft4TouchControl)i)) continue;
        if (i == Theft4TouchMove) {
            result.controls[i] = theft4_touch_centered_box(4.18 * unit, bottom, 1.38 * unit, 1.38 * unit);
            continue;
        }
        result.controls[i] = theft4_touch_centered_box(
            width * .5 - 1.58 * unit + (extras % 4) * 1.06 * unit,
            (1.75 + (extras / 4) * 1.04) * unit, .94 * unit, .94 * unit);
        ++extras;
    }

    for (int i = 0; i < Theft4TouchControlCount; ++i) {
        const Theft4HUDPlacement placement = profile->controls[i];
        const Theft4TouchRect box = result.controls[i];
        const double scale = theft4_hud_limit(placement.scale, .75, 1.65, 1);
        const double w = fmin(width, box.width * scale), h = fmin(height, box.height * scale);
        const double centerX = box.x + box.width * .5, centerY = box.y + box.height * .5;
        const double x = placement.positioned ? theft4_hud_limit(placement.x, 0, 1, centerX / width) * width : centerX;
        const double y = placement.positioned ? theft4_hud_limit(placement.y, 0, 1, centerY / height) * height : centerY;
        result.controls[i] = theft4_touch_centered_box(
            theft4_hud_limit(x, w * .5, width - w * .5, w * .5),
            theft4_hud_limit(y, h * .5, height - h * .5, h * .5), w, h);
    }

    const Theft4TouchRect stick = result.controls[Theft4TouchMove];
    const double radius = stick.width * .5;
    const bool freeOrigin = (result.primary & theft4_hud_bit(Theft4TouchMove)) &&
                            !profile->controls[Theft4TouchMove].positioned;
    if (freeOrigin) {
        const double bottomEdge = height - .12 * unit;
        result.movementArea = (Theft4TouchRect){0, height * .47, width * .37, bottomEdge - height * .47};
        const double left = radius + .12 * unit;
        const double top = fmin(bottomEdge - radius, height * .47 + radius);
        const double rightEdge = fmax(left, result.movementArea.width - radius);
        result.stickOrigins = (Theft4TouchRect){left, top, rightEdge - left, bottomEdge - radius - top};
    } else {
        const double x = stick.x + radius, y = stick.y + radius, travel = radius * .24;
        const double left = fmax(radius, x - travel), rightEdge = fmin(width - radius, x + travel);
        const double top = fmax(radius, y - travel), bottomEdge = fmin(height - radius, y + travel);
        result.stickOrigins = (Theft4TouchRect){left, top, rightEdge - left, bottomEdge - top};
        result.movementArea = (Theft4TouchRect){left - radius, top - radius,
            rightEdge - left + 2 * radius, bottomEdge - top + 2 * radius};
    }
    return result;
}

static inline bool theft4_hud_uses_camera(Theft4HUDContext context) {
    return context == Theft4HUDOnFoot || context == Theft4HUDVehicle;
}