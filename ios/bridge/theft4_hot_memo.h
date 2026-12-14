#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <utility>

namespace theft4 {
// Bounded worker-local exact memo. Hash selects a set only: callers MUST
// compare complete keys in Find. Values never move while the memo lives.
template<class Value, std::size_t Sets, std::size_t Ways>
class HotMemo {
  static_assert(Sets && !(Sets & (Sets-1)) && Ways);
  struct Slot { bool valid=false; std::uint64_t hash=0; Value value{}; };
  struct Set { std::array<Slot,Ways> slots{}; std::size_t next=0; };
  std::array<Set,Sets> sets_{};
 public:
  template<class Match> Value* Find(std::uint64_t hash, Match&& match) {
    auto& set=sets_[hash&(Sets-1)];
    for(auto& slot:set.slots)
      if(slot.valid&&slot.hash==hash&&match(slot.value))return &slot.value;
    return nullptr;
  }
  template<class Fill> Value* Store(std::uint64_t hash, Fill&& fill) {
    auto& set=sets_[hash&(Sets-1)];
    Slot* dst=nullptr;
    for(auto& slot:set.slots)if(!slot.valid){dst=&slot;break;}
    if(!dst){dst=&set.slots[set.next];set.next=(set.next+1)%Ways;}
    dst->valid=false;
    fill(dst->value);
    dst->hash=hash;dst->valid=true;
    return &dst->value;
  }
  void Clear() { for(auto& set:sets_){for(auto& slot:set.slots)slot=Slot{};set.next=0;} }
};
inline std::uint64_t HotMemoMix(std::uint64_t x) noexcept {
  x^=x>>30;x*=0xbf58476d1ce4e5b9ULL;
  x^=x>>27;x*=0x94d049bb133111ebULL;
  return x^(x>>31);
}
}
