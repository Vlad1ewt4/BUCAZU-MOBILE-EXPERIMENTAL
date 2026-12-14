#pragma once
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif
// Host-endian snapshot. The Xbox bridge performs guest-endian conversion.
typedef struct theft4_touch_pad {
    uint16_t buttons;
    uint8_t left_trigger, right_trigger;
    int16_t lx, ly, rx, ry;
} theft4_touch_pad;

typedef enum {
    Theft4HUDOnFoot,
    Theft4HUDVehicle,
    Theft4HUDPhone,
    Theft4HUDMenu,
    Theft4HUDContextCount,
} Theft4HUDContext;

void theft4_touch_store(theft4_touch_pad state);
void theft4_touch_cancel(theft4_touch_pad remaining);
void theft4_touch_reset(void);
void theft4_touch_add_look(double x, double y);
void theft4_touch_cancel_look(void);
// Merge user-0 physical input with touch; returns a coherent packet number.
uint32_t theft4_touch_merge(theft4_touch_pad *physical);
void theft4_touch_observe_context(void (*changed)(void));
bool theft4_touch_context_observed(void);
Theft4HUDContext theft4_touch_context(void);
void theft4_touch_publish_context(Theft4HUDContext context);
#ifdef __cplusplus
}
#endif
