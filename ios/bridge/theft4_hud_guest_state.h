#pragma once

#include "theft4_touch_input.h"

namespace theft4::hud {
// Addresses and transitions verified by gta4_input_hooks.cpp for the
// supported title update. Readers return an empty optional for unmapped pages.
template<class Read8, class Read32>
Theft4HUDContext ReadContext(Read8 byte, Read32 word) {
    if (byte(0x82BFA144).value_or(0)) {
        const auto transition = word(0x82BFA13C);
        if (transition && *transition != 2 && *transition != 6) return Theft4HUDMenu;
    }
    if (byte(0x831D4DD4).value_or(0) && byte(0x831D534C).value_or(1) == 0) {
        const auto index = word(0x82B3A0F0).value_or(64);
        if (index < 64) {
            const auto widget = word(0x82B39990 + index * 4).value_or(0);
            if (widget && byte(uint64_t(widget) + 17).value_or(1) == 0) return Theft4HUDPhone;
        }
    }
    const auto player = word(0x82A98778).value_or(4);
    if (player < 4) {
        const auto info = word(0x82C01C70 + player * 4).value_or(0);
        if (info) {
            const auto ped = word(uint64_t(info) + 1400).value_or(0);
            if (ped && (word(uint64_t(ped) + 572).value_or(0) & 0x20000000u) != 0 &&
                word(uint64_t(ped) + 2688).value_or(0)) return Theft4HUDVehicle;
        }
    }
    return Theft4HUDOnFoot;
}
}
