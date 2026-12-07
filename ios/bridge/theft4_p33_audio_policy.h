#pragma once
#include <stdint.h>
#include <stddef.h>
namespace theft4::audio {
// A positive-zero step leaves a normal finite gain (or positive zero)
// bit-identical after each addition, including with flush-to-zero enabled.
// Reject negative zero, subnormal, infinity and NaN gain lanes.
inline constexpr bool P33GainLaneEligible(uint32_t bits) noexcept {
  const uint32_t exponent=bits&0x7f800000u;
  return bits==0u||(exponent!=0u&&exponent!=0x7f800000u);
}
inline constexpr size_t P33RingFirstSpan(size_t offset,size_t count,size_t capacity) noexcept {
  const size_t tail=capacity-offset;
  return count<tail?count:tail;
}
}  // namespace theft4::audio
