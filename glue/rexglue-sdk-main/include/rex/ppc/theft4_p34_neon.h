#pragma once
#include <arm_neon.h>

namespace rex::ppc::p34 {
// Inputs are the native little-endian byte representation of SIMDe vectors.
inline uint8x16_t Permute(uint8x16_t a,uint8x16_t b,uint8x16_t c) {
  const uint8x16x2_t table{{a,b}};
  // Match existing two PSHUFBs + byte blend: bit 4 selects the table,
  // the low nibble is reversed. Other control bits are ignored.
  return vqtbl2q_u8(table,veorq_u8(vandq_u8(c,vdupq_n_u8(31)),vdupq_n_u8(15)));
}
inline uint8x16_t OctetShift(uint8x16_t a,uint8x16_t b,bool left) {
  const uint8_t n=(vgetq_lane_u8(b,0)>>3)&15;
  const uint8x16_t lanes={0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15};
  // TBL zeroes out-of-range indices, including unsigned underflow.
  return vqtbl1q_u8(a,left?vsubq_u8(lanes,vdupq_n_u8(n)):vaddq_u8(lanes,vdupq_n_u8(n)));
}
inline uint8x16_t ShiftLeft16(uint8x16_t a,uint8x16_t b) {
  const auto n=vminq_u16(vreinterpretq_u16_u8(b),vdupq_n_u16(16));
  return vreinterpretq_u8_u16(vshlq_u16(vreinterpretq_u16_u8(a),vreinterpretq_s16_u16(n)));
}
inline uint8x16_t ShiftRight16(uint8x16_t a,uint8x16_t b) {
  const auto n=vminq_u16(vreinterpretq_u16_u8(b),vdupq_n_u16(16));
  return vreinterpretq_u8_u16(vshlq_u16(vreinterpretq_u16_u8(a),vnegq_s16(vreinterpretq_s16_u16(n))));
}
inline uint8x16_t ShiftArithmetic16(uint8x16_t a,uint8x16_t b) {
  const auto n=vminq_u16(vreinterpretq_u16_u8(b),vdupq_n_u16(16));
  return vreinterpretq_u8_s16(vshlq_s16(vreinterpretq_s16_u8(a),vnegq_s16(vreinterpretq_s16_u16(n))));
}
inline uint8x16_t ShiftLeft8(uint8x16_t a,uint8x16_t b) {
  return vshlq_u8(a,vreinterpretq_s8_u8(vminq_u8(b,vdupq_n_u8(8))));
}
} // namespace rex::ppc::p34
