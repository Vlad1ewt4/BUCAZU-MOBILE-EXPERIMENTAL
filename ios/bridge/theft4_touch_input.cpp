#include "theft4_touch_input.h"
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <mutex>

namespace {
std::mutex mutex;
theft4_touch_pad touch{}, previous{};
uint16_t pending_buttons = 0;
uint8_t pending_left_trigger = 0, pending_right_trigger = 0;
using Clock = std::chrono::steady_clock;
Clock::time_point last_look;
double pending_look_x = 0, pending_look_y = 0;
uint32_t packet = 0;
std::atomic<Theft4HUDContext> hud_context{Theft4HUDOnFoot};
std::atomic<void (*)(void)> context_changed{nullptr};
bool Equal(theft4_touch_pad a, theft4_touch_pad b) {
    return a.buttons == b.buttons && a.left_trigger == b.left_trigger &&
        a.right_trigger == b.right_trigger && a.lx == b.lx && a.ly == b.ly &&
        a.rx == b.rx && a.ry == b.ry;
}
void MergeStick(int16_t tx, int16_t ty, int16_t &px, int16_t &py) {
    // Choose a whole stick vector, never synthesize a diagonal from two devices.
    const auto magnitude = [](int16_t x, int16_t y) {
        return int64_t(x) * x + int64_t(y) * y;
    };
    if (magnitude(tx, ty) > magnitude(px, py)) { px = tx; py = ty; }
}
}
void theft4_touch_store(theft4_touch_pad state) {
    std::lock_guard lock(mutex);
    // UIKit can finish a short tap between two guest controller polls.
    pending_buttons |= state.buttons & ~touch.buttons;
    if (!touch.left_trigger && state.left_trigger)
        pending_left_trigger = std::max(pending_left_trigger, state.left_trigger);
    if (!touch.right_trigger && state.right_trigger)
        pending_right_trigger = std::max(pending_right_trigger, state.right_trigger);
    touch = state;
}
void theft4_touch_cancel(theft4_touch_pad remaining) {
    std::lock_guard lock(mutex);
    pending_buttons &= ~(touch.buttons & ~remaining.buttons);
    if (touch.left_trigger && !remaining.left_trigger) pending_left_trigger = 0;
    if (touch.right_trigger && !remaining.right_trigger) pending_right_trigger = 0;
    touch = remaining;
}
void theft4_touch_reset(void) {
    std::lock_guard lock(mutex);
    touch = {};
    pending_buttons = 0;
    pending_left_trigger = pending_right_trigger = 0;
    pending_look_x = pending_look_y = 0;
}
void theft4_touch_add_look(double x, double y) {
    if (!std::isfinite(x) || !std::isfinite(y) || (x == 0 && y == 0)) return;
    std::lock_guard lock(mutex);
    const auto now = Clock::now();
    if (now - last_look > std::chrono::milliseconds(150)) pending_look_x = pending_look_y = 0;
    pending_look_x = std::clamp(pending_look_x + x, -2.0, 2.0);
    pending_look_y = std::clamp(pending_look_y + y, -2.0, 2.0);
    last_look = now;
}
void theft4_touch_cancel_look(void) {
    std::lock_guard lock(mutex);
    pending_look_x = pending_look_y = 0;
}
void theft4_touch_observe_context(void (*changed)(void)) {
    context_changed.store(changed);
}
bool theft4_touch_context_observed(void) { return context_changed.load() != nullptr; }
Theft4HUDContext theft4_touch_context(void) { return hud_context.load(); }
void theft4_touch_publish_context(Theft4HUDContext context) {
    if (context < Theft4HUDOnFoot || context >= Theft4HUDContextCount) return;
    if (hud_context.exchange(context) != context) {
        if (auto changed = context_changed.load()) changed();
    }
}
uint32_t theft4_touch_merge(theft4_touch_pad *physical) {
    std::lock_guard lock(mutex);
    physical->buttons |= touch.buttons | pending_buttons;
    physical->left_trigger = std::max({physical->left_trigger, touch.left_trigger, pending_left_trigger});
    physical->right_trigger = std::max({physical->right_trigger, touch.right_trigger, pending_right_trigger});
    pending_buttons = 0;
    pending_left_trigger = pending_right_trigger = 0;
    MergeStick(touch.lx, touch.ly, physical->lx, physical->ly);
    MergeStick(touch.rx, touch.ry, physical->rx, physical->ry);
    if (pending_look_x != 0 || pending_look_y != 0) {
        if (Clock::now() - last_look <= std::chrono::milliseconds(150)) {
            const double scale = 32767 / std::max(1.0, std::hypot(pending_look_x, pending_look_y));
            MergeStick(int16_t(std::lround(pending_look_x * scale)),
                       int16_t(std::lround(pending_look_y * scale)), physical->rx, physical->ry);
        }
        pending_look_x = pending_look_y = 0;
    }
    if (!Equal(*physical, previous)) { ++packet; previous = *physical; }
    return packet;
}
