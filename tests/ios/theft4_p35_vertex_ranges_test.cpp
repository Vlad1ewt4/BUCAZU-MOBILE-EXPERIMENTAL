#include "native_p35_vertex_ranges.h"
#include <cassert>
#include <cstdio>
#include <random>
#include <thread>
#include <vector>
using namespace rex::graphics::gta4_native;
int main(){
  std::mt19937 rng(35);
  size_t compared=0,bytes=0;
  for(unsigned t=0;t<400;++t){
    NativeMetalVertexConversionPlan p;
    p.stride=4*(1+rng()%65);
    uint32_t offset=4*(rng()%32);
    p.count=t%9;
    for(uint32_t i=0;i<p.count;++i){
      auto& w=p.writes[i];w.kind=1+rng()%3;
      w.components_16=1+rng()%4;
      const uint32_t width=w.kind==1?w.components_16*2:4;
      if(width>p.stride){w.kind=2;w.components_16=0;}
      const uint32_t actual=w.kind==1?w.components_16*2:4;
      w.offset=rng()%(p.stride-actual+1);
    }
    const size_t size=p35::kMinimumBytes+rng()%65536;
    std::vector<uint8_t> src(size),a(size),b(size);
    for(auto& v:src)v=uint8_t(rng());
    const auto s=p35::Split(p,size,offset);assert(s&&s%4==0);
    const auto expected=ConvertNativeMetalVertexPayload(a.data(),src.data(),size,p,offset);
    p35::Job job{b.data(),src.data(),size,s,p,offset};
    std::thread helper([&]{job.Run(1);});job.Run(0);helper.join();
    const auto actual=job.Result();
    assert(a==b&&actual.components_16==expected.components_16&&actual.dec3n==expected.dec3n&&actual.color_uint==expected.color_uint);
    ++compared;bytes+=size;
  }
  NativeMetalVertexConversionPlan p;p.count=1;p.stride=8;p.writes[0]={6,0,3};
  assert(!p35::Split(p,524288,0));p.writes[0].offset=0;
  p.whole_records=false;assert(!p35::Split(p,524288,0));p.whole_records=true;
  assert(!p35::Split(p,524288,1));assert(!p35::Split(p,524288,524288));
  assert(!p35::Split(p,1000,0));p.stride=7;assert(!p35::Split(p,524288,0));
  std::printf("P35: %zu parallel differential cases, %zu bytes, fallback checks passed\n",compared,bytes);
}
