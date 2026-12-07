#include "rex/ppc/theft4_p34_neon.h"
#include <array>
#include <cassert>
#include <cstdint>
#include <cstring>
#include <random>
#include <cstdio>
using namespace rex::ppc::p34;
using Bytes=std::array<uint8_t,16>;
static Bytes bytes(uint8x16_t x){Bytes b;vst1q_u8(b.data(),x);return b;}
static uint16_t lane(const Bytes& b,unsigned i){return uint16_t(b[2*i])|(uint16_t(b[2*i+1])<<8);}
static void put(Bytes& b,unsigned i,uint16_t x){b[2*i]=uint8_t(x);b[2*i+1]=uint8_t(x>>8);}
int main(){
  std::mt19937 rng(34);
  for(unsigned t=0;t<100000;++t){
    Bytes a,b,c,expected{};for(unsigned i=0;i<16;++i){a[i]=rng();b[i]=rng();c[i]=rng();}
    auto av=vld1q_u8(a.data()),bv=vld1q_u8(b.data()),cv=vld1q_u8(c.data());
    for(unsigned i=0;i<16;++i)expected[i]=(c[i]&16?b:a)[15-(c[i]&15)];
    assert(bytes(Permute(av,bv,cv))==expected);
    unsigned n=(b[0]>>3)&15;
    for(unsigned i=0;i<16;++i)expected[i]=i>=n?a[i-n]:0;
    assert(bytes(OctetShift(av,bv,true))==expected);
    for(unsigned i=0;i<16;++i)expected[i]=i+n<16?a[i+n]:0;
    assert(bytes(OctetShift(av,bv,false))==expected);
    for(unsigned i=0;i<16;++i)expected[i]=b[i]<8?uint8_t(unsigned(a[i])<<b[i]):0;
    assert(bytes(ShiftLeft8(av,bv))==expected);
    // Exhaust every 16-bit count in lane zero; randomize all other lanes.
    put(b,0,uint16_t(t));bv=vld1q_u8(b.data());
    for(unsigned i=0;i<8;++i){unsigned x=lane(a,i),s=lane(b,i);put(expected,i,s<16?uint16_t(x<<s):0);}
    assert(bytes(ShiftLeft16(av,bv))==expected);
    for(unsigned i=0;i<8;++i){unsigned x=lane(a,i),s=lane(b,i);put(expected,i,s<16?uint16_t(x>>s):0);}
    assert(bytes(ShiftRight16(av,bv))==expected);
    for(unsigned i=0;i<8;++i){unsigned x=lane(a,i),s=lane(b,i);const bool neg=x&0x8000;uint16_t y=s>=16?(neg?0xffff:0):uint16_t((x>>s)|(neg?(0xffffu<<(16-s)):0));put(expected,i,y);}
    assert(bytes(ShiftArithmetic16(av,bv))==expected);
  }
  std::puts("P34: 100000 native NEON differential vectors passed");
}
