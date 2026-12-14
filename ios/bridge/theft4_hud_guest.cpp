#include "theft4_hud_guest_state.h"

#include <chrono>
#include <optional>
#include <rex/runtime.h>

#include "gta4_init.h"

namespace {
std::optional<uint32_t> ReadGuest(const uint8_t* base, uint64_t address, uint32_t bytes) {
    const uint64_t last = address + bytes - 1;
    if (!base || !address || last > UINT32_MAX) return {};
    auto* kernel = REX_KERNEL_STATE();
    auto* memory = kernel ? kernel->memory() : nullptr;
    auto* heap = memory ? memory->LookupHeap(uint32_t(address)) : nullptr;
    if (!heap || heap != memory->LookupHeap(uint32_t(last))) return {};
    const auto access = heap->QueryRangeAccess(uint32_t(address), uint32_t(last));
    using rex::memory::PageAccess;
    if (access != PageAccess::kReadOnly && access != PageAccess::kReadWrite &&
        access != PageAccess::kExecuteReadOnly && access != PageAccess::kExecuteReadWrite)
        return {};
    const volatile uint8_t* data = base + address;
    uint32_t result = 0;
    for (uint32_t i = 0; i < bytes; ++i) result = (result << 8) | data[i];
    return result;
}
}

// A separate anchor ensures the strong input wrapper is loaded from the app
// bridge archive even when the generated registry also has a weak entry.
extern "C" void theft4_hud_guest_link_anchor() {}

extern "C" void sub_828CCD60(PPCContext& ctx, uint8_t* base) {
    __imp__sub_828CCD60(ctx, base);
    if (!theft4_touch_context_observed()) return;
    using Clock = std::chrono::steady_clock;
    static thread_local Clock::time_point next_sample;
    const auto now = Clock::now();
    if (now < next_sample) return;
    next_sample = now + std::chrono::milliseconds(100);
    theft4_touch_publish_context(theft4::hud::ReadContext(
        [&](uint64_t address) { return ReadGuest(base, address, 1); },
        [&](uint64_t address) { return ReadGuest(base, address, 4); }));
}
