#pragma once
#include <algorithm>
#include <array>
#include <compare>
#include <cstdint>
#include <cstddef>
#include <cstring>
#include <optional>
#include <type_traits>
#if defined(__APPLE__) && defined(__aarch64__) && defined(__ARM_NEON)
#include <arm_neon.h>
#endif

namespace rex::graphics::gta4_native {
// Describes the writes made after whole-buffer endian conversion, rather than
// the identities of shaders that happen to require those same writes.
struct NativeMetalVertexConversionPlan {
  struct Write {
    uint32_t offset=0,components_16=0,kind=0; // 1: halfwords, 2: DEC3N, 3: uint color
    auto operator<=>(const Write&) const = default;
  };
  std::array<Write,32> writes{};
  uint32_t count=0,stride=0;
  bool whole_records=true;
  auto operator<=>(const NativeMetalVertexConversionPlan&) const = default;
  uint32_t Offset(uint32_t offset) const {
    if(!count)return 0; // Only the shader-independent endian copy is needed.
    return whole_records?offset%stride:offset;
  }
};
struct NativeMetalVertexConversionCounts {
  uint64_t components_16=0,dec3n=0,color_uint=0;
};

// Each byte is (source[select] & keep) | set, local to a 16-byte lane.
// Compile once per immutable recipe, including declaration-order overlaps.
// A zero period leaves the exact tiled/scalar implementation in charge.
struct NativeMetalVertexShuffle {
  std::array<uint8_t,64> select{},keep{},set{};
  uint32_t period=0;
  bool masked=false;
  NativeMetalVertexConversionCounts counts;
};

inline NativeMetalVertexShuffle BuildNativeMetalVertexShuffle(
    const NativeMetalVertexConversionPlan& plan) {
  if(!plan.count||!plan.whole_records||!plan.stride||plan.stride%4||plan.stride>64)return {};
  uint32_t period=plan.stride;
  while(period%16)period+=plan.stride;
  if(period>64)return {};
  NativeMetalVertexShuffle result;
  result.period=period;
  result.keep.fill(255);
  for(uint32_t i=0;i<period;++i)result.select[i]=(i%16)^3;
  for(uint32_t base=0;base<period;base+=plan.stride) {
    for(uint32_t n=0;n<plan.count;++n) {
      const auto& w=plan.writes[n];
      const size_t width=w.kind==1?size_t(w.components_16)*2:4;
      if(!width||width>plan.stride||w.offset>plan.stride-width)return {};
      const uint32_t i=base+w.offset;
      if(w.kind==1) {
        for(uint32_t j=0;j<width;++j) {
          const uint32_t d=i+j,s=i+(j^1);
          if(s/16!=d/16)return {};
          result.select[d]=s%16;result.keep[d]=255;result.set[d]=0;
        }
        ++result.counts.components_16;
      } else if(w.kind==2) {
        // DEC3N high bits on the little-endian Apple CPU.
        result.keep[i+3]&=0x3f;
        result.set[i+3]=(result.set[i+3]&0x3f)|0x40;
        result.masked=true;++result.counts.dec3n;
      } else if(w.kind==3) {
        if(i/16!=(i+2)/16)return {};
        std::swap(result.select[i],result.select[i+2]);
        std::swap(result.keep[i],result.keep[i+2]);
        std::swap(result.set[i],result.set[i+2]);
        ++result.counts.color_uint;
      } else return {};
    }
  }
  return result;
}

struct NativeMetalVertexConversion {
  NativeMetalVertexConversionPlan plan;
  uint64_t identity=0; // Monotonic allocation identity, never a content hash.
  NativeMetalVertexShuffle shuffle;
  NativeMetalVertexConversion()=default;
  NativeMetalVertexConversion(const NativeMetalVertexConversionPlan& p,uint64_t id)
      :plan(p),identity(id),shuffle(BuildNativeMetalVertexShuffle(p)) {}
};

// Execute the already admitted semantic recipe. Unknown layouts continue to
// use the declaration/shader converter. Writes retain declaration order,
// including overlapping fields, incomplete records and unaligned streams.
inline NativeMetalVertexConversionCounts ConvertNativeMetalVertexPayload(
    uint8_t* destination,const uint8_t* source,size_t size,
    const NativeMetalVertexConversionPlan& plan,uint32_t offset,
    [[maybe_unused]] const NativeMetalVertexShuffle* shuffle=nullptr) {
  NativeMetalVertexConversionCounts counts;
  const auto endian=[&](size_t begin,size_t end) {
    size_t i=begin;
#if defined(__APPLE__) && defined(__aarch64__) && defined(__ARM_NEON)
    for(;end-i>=16;i+=16)
      vst1q_u8(destination+i,vrev32q_u8(vld1q_u8(source+i)));
#endif
    for(;end-i>=4;i+=4) {
      uint32_t value;std::memcpy(&value,source+i,4);
      value=__builtin_bswap32(value);std::memcpy(destination+i,&value,4);
    }
    if(i<end)std::memcpy(destination+i,source+i,end-i);
  };
  const auto writes=[&](size_t begin,size_t end) {
    for(uint32_t n=0;n<plan.count;++n) {
      const auto& write=plan.writes[n];
      const size_t width=write.kind==1?size_t(write.components_16)*2:4;
      if(width>end-begin||write.offset>end-begin-width)continue;
      for(size_t i=begin+write.offset;i<=end-width;i+=plan.stride) {
        if(write.kind==1) {
          for(uint32_t c=0;c<write.components_16;++c) {
            uint16_t value;std::memcpy(&value,source+i+c*2,2);
            value=__builtin_bswap16(value);std::memcpy(destination+i+c*2,&value,2);
          }
          ++counts.components_16;
        } else if(write.kind==2) {
          uint32_t value;std::memcpy(&value,destination+i,4);
          value=(value&0x3FFFFFFF)|0x40000000;std::memcpy(destination+i,&value,4);
          ++counts.dec3n;
        } else if(write.kind==3) {
          std::swap(destination[i],destination[i+2]);++counts.color_uint;
        }
      }
    }
  };
  if(!plan.count||!plan.stride||offset>=size) {endian(0,size);return counts;}
  // Small record-aligned tiles keep endian conversion and fixups in cache.
  // Word boundaries must match the original whole-buffer endian operation.
  // Cross-record fields use the original whole-buffer, element-major order.
  if(plan.whole_records&&!(plan.stride%4)&&!(offset%4)) {
    endian(0,offset);
#if defined(__APPLE__) && defined(__aarch64__) && defined(__ARM_NEON)
    if(shuffle&&shuffle->period&&size-offset>=256) {
      const size_t period=shuffle->period,blocks=(size-offset)/period;
      const size_t tail=offset+blocks*period;
      // The selectors are loop invariants. Specialize the lane count so the
      // common layouts keep them in registers for the entire upload.
      const auto convert=[&]<size_t lanes,bool masked>() {
        uint8x16_t select[lanes],keep[lanes],set[lanes];
        for(size_t j=0;j<lanes;++j) {
          select[j]=vld1q_u8(shuffle->select.data()+16*j);
          if constexpr(masked) {
            keep[j]=vld1q_u8(shuffle->keep.data()+16*j);
            set[j]=vld1q_u8(shuffle->set.data()+16*j);
          }
        }
        for(size_t pos=offset;pos<tail;pos+=16*lanes) {
          for(size_t j=0;j<lanes;++j) {
            auto v=vqtbl1q_u8(vld1q_u8(source+pos+16*j),select[j]);
            if constexpr(masked)v=vorrq_u8(vandq_u8(v,keep[j]),set[j]);
            vst1q_u8(destination+pos+16*j,v);
          }
        }
      };
      const auto dispatch=[&]<size_t lanes>() {
        if(shuffle->masked)convert.template operator()<lanes,true>();
        else convert.template operator()<lanes,false>();
      };
      switch(period) {
        case 16:dispatch.template operator()<1>();break;
        case 32:dispatch.template operator()<2>();break;
        case 48:dispatch.template operator()<3>();break;
        case 64:dispatch.template operator()<4>();break;
      }
      counts.components_16=blocks*shuffle->counts.components_16;
      counts.dec3n=blocks*shuffle->counts.dec3n;
      counts.color_uint=blocks*shuffle->counts.color_uint;
      if(tail<size) {endian(tail,size);writes(tail,size);}
      return counts;
    }
#endif
    const size_t tile=std::max(size_t(1),size_t(4096)/plan.stride)*plan.stride;
    for(size_t begin=offset;begin<size;) {
      const size_t end=begin+std::min(tile,size-begin);
      endian(begin,end);writes(begin,end);begin=end;
    }
  } else {endian(0,size);writes(offset,size);}
  return counts;
}

template<class Declaration,class Shader,class ComponentCount,class Location>
std::optional<NativeMetalVertexConversionPlan> BuildNativeMetalVertexConversionPlan(
    const Declaration& declaration,const Shader& shader,uint32_t stream,uint32_t stride,
    ComponentCount component_count,Location location) {
  if(!stride)return std::nullopt;
  NativeMetalVertexConversionPlan plan;plan.stride=stride;
  for(const auto& element:declaration.elements) {
    if(element.stream!=stream||element.offset>=stride)continue;
    const auto input=std::find_if(shader.vertex_inputs.begin(),shader.vertex_inputs.end(),
        [&](const auto& value){return value.location==location(element.usage,element.usage_index);});
    if(input==shader.vertex_inputs.end())continue;
    const uint32_t components=component_count(element.type);
    using Numeric=std::remove_cvref_t<decltype(input->numeric_type)>;
    const uint32_t kind=components?1:element.type==0x1A2187?2:
        element.type==0x182886&&input->numeric_type==Numeric::kUnsignedInteger?3:0;
    if(!kind)continue;
    if(plan.count==plan.writes.size())return std::nullopt;
    plan.writes[plan.count++]={element.offset,components,kind};
    const uint32_t width=components?components*2:4;
    // Earlier records may be converted too only when their writes cannot
    // extend into the requested record. Overlapping writes WITHIN a record
    // retain their original declaration order.
    if(width>stride-element.offset)plan.whole_records=false;
  }
  if(!plan.count)plan.stride=0;
  return plan;
}
} // namespace rex::graphics::gta4_native
