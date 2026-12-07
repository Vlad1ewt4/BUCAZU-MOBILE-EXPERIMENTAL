#include "theft4_p38_depth_view.h"
#include <cassert>
#include <cstdint>
#include <initializer_list>
using theft4::metal::P38CanReuseDepthTexture;
using theft4::metal::P38DepthViewShape;

int main() {
  constexpr P38DepthViewShape valid{true,true,true,true,true,true,true,1,1,1,0,1,0,1};
  static_assert(P38CanReuseDepthTexture(valid));
  assert(P38CanReuseDepthTexture(valid));
  auto reject=valid;
  reject.enabled=false; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.depth_aspect=false; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.texture_2d_view=false; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.texture_2d_storage=false; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.native_depth32_float=false; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.identity_swizzle=false; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.format_matches=false; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.samples=4; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.storage_levels=2; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.storage_layers=6; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.view_level=1; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.view_levels=2; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.view_slice=1; assert(!P38CanReuseDepthTexture(reject)); reject=valid;
  reject.view_slices=6; assert(!P38CanReuseDepthTexture(reject));

  // Deterministic exhaustive cross-product over the boolean contract and
  // representative range/sample values, checked against the specification.
  uint64_t checked=0;
  for(uint32_t mask=0;mask<128;++mask) {
    for(uint32_t samples : {1u,2u,4u})
    for(uint32_t levels : {1u,2u})
    for(uint32_t layers : {1u,6u})
    for(uint32_t level : {0u,1u})
    for(uint32_t view_levels : {1u,2u})
    for(uint32_t slice : {0u,1u})
    for(uint32_t view_slices : {1u,6u}) {
      P38DepthViewShape s{
        bool(mask&1),bool(mask&2),bool(mask&4),bool(mask&8),bool(mask&16),bool(mask&32),bool(mask&64),
        samples,levels,layers,level,view_levels,slice,view_slices};
      const bool expected=s.enabled&&s.depth_aspect&&s.texture_2d_view&&s.texture_2d_storage&&
        s.native_depth32_float&&s.identity_swizzle&&s.format_matches&&s.samples==1&&
        s.storage_levels==1&&s.storage_layers==1&&s.view_level==0&&s.view_levels==1&&
        s.view_slice==0&&s.view_slices==1;
      assert(P38CanReuseDepthTexture(s)==expected);
      ++checked;
    }
  }
  assert(checked==128ull*3*2*2*2*2*2*2);
  return 0;
}