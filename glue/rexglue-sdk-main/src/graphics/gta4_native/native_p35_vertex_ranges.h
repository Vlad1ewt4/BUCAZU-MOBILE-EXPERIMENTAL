#pragma once
#include "native_metal_vertex_conversion.h"
#include <cstddef>
#include <cstdint>

namespace rex::graphics::gta4_native::p35 {
inline constexpr size_t kMinimumBytes = 512 * 1024;

// A zero return means retain the authoritative serial conversion. Split only
// at a whole-record, word-aligned boundary. The source is immutable and the
// caller supplies a separate destination allocation.
inline size_t Split(const NativeMetalVertexConversionPlan& plan,
                    size_t size,uint32_t offset) noexcept {
  if(size<kMinimumBytes)return 0;
  if(!plan.count)return (size/2)&~size_t(63);
  if(!plan.whole_records||!plan.stride||(plan.stride%4)||(offset%4)||
     offset>=size/2||plan.count>plan.writes.size())return 0;
  // Independently verify the admission invariant rather than trusting a flag.
  for(uint32_t n=0;n<plan.count;++n){
    const auto& w=plan.writes[n];
    if(w.kind<1||w.kind>3)return 0;
    const uint64_t width=w.kind==1?uint64_t(w.components_16)*2:4;
    if(!width||uint64_t(w.offset)+width>plan.stride)return 0;
  }
  const size_t split=offset+((size/2-offset)/plan.stride)*plan.stride;
  if(split<size/4||size-split<size/4)return 0;
  return split;
}

struct Job {
  uint8_t* destination;
  const uint8_t* source;
  size_t size,split;
  const NativeMetalVertexConversionPlan& plan;
  uint32_t offset;
  NativeMetalVertexConversionCounts counts[2]{};

  void Run(size_t lane) {
    const size_t begin=lane?split:0;
    const size_t end=lane?size:split;
    counts[lane]=ConvertNativeMetalVertexPayload(destination+begin,
        source+begin,end-begin,plan,lane?0:offset);
  }
  NativeMetalVertexConversionCounts Result() const noexcept {
    return {counts[0].components_16+counts[1].components_16,
            counts[0].dec3n+counts[1].dec3n,
            counts[0].color_uint+counts[1].color_uint};
  }
};
} // namespace rex::graphics::gta4_native::p35
