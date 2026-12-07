#include "../../ios/bridge/theft4_p33_audio_policy.h"
#include <array>
#include <bit>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <random>
#include <vector>
using namespace theft4::audio;
int main(){
  assert(P33GainLaneEligible(0)&&P33GainLaneEligible(0x3f800000u));
  assert(P33GainLaneEligible(0xbf800000u)&&P33GainLaneEligible(0x00800000u));
  for(uint32_t bits:{0x80000000u,1u,0x807fffffu,0x7f800000u,0xff800000u,0x7fc00000u})
    assert(!P33GainLaneEligible(bits));
  std::mt19937 rng(33);size_t accepted=0;
  for(size_t n=0;n<100000;++n){
    uint32_t bits=rng();
    if(!P33GainLaneEligible(bits))continue;
    ++accepted;
    float g=std::bit_cast<float>(bits);
    for(int i=0;i<64;++i){volatile float step=0.0f;g=g+step;assert(std::bit_cast<uint32_t>(g)==bits);}
  }
  constexpr size_t cap=16384,block=256;
  for(size_t off=0;off<cap;++off){
    size_t first=P33RingFirstSpan(off,block,cap);
    assert(first<=block&&off+first<=cap&&first+(block-first)==block);
    for(size_t i=0;i<block;++i){size_t dst=i<first?off+i:i-first;assert(dst==(off+i)%cap);}
  }
  std::printf("PASS: %zu eligible gains, 100000 bit patterns, 16384 ring offsets\n",accepted);
}
