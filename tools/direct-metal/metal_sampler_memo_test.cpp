#include "native_metal_sampler_memo.h"
#include <cassert>
#include <iostream>
#include <random>

using rex::graphics::gta4_native::NativeMetalSamplerMemo;
int main() {
  using Memo = NativeMetalSamplerMemo<int, 1>;
  Memo cache;
  Memo::Key key{1,2,3,4,5,6,7,8,9};
  auto owner = std::make_shared<const int>(42);
  std::weak_ptr<const int> weak = owner;
  assert(!cache.Find(key));
  cache.Store(key, owner);
  owner.reset();
  assert(!weak.expired() && *cache.Find(key) == 42);
  for (size_t i=0; i<key.size(); ++i) {
    auto changed=key;
    ++changed[i];
    assert(!cache.Find(changed)); // all fields required, even at same slot
  }
  auto other = key;
  ++other[0];
  cache.Store(other, std::make_shared<const int>(17));
  assert(weak.expired() && !cache.Find(key) && *cache.Find(other)==17);
  cache.Store(other, {});
  assert(*cache.Find(other)==17);
  cache.Clear();
  assert(!cache.Find(other));
  NativeMetalSamplerMemo<int> many;
  std::mt19937 rng(1927);
  for(int i=0;i<100000;++i) {
    Memo::Key k{};
    for(auto& word:k) word=rng();
    assert(!many.Find(k));
    many.Store(k,std::make_shared<const int>(i));
    assert(*many.Find(k)==i);
  }
  many.Clear();
  std::cout<<"PASS: exact recipe, collision, ownership, reset, 100000 insertions\n";
}
