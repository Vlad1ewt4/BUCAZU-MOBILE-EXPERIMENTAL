#pragma once
#include <array>
#include <bit>
#include <cstddef>
#include <cstdint>
#include <memory>

namespace theft4::p36 {
// Submission-local key: neither a hash nor a pointer alone is identity.
// Weak owners prevent ABA without extending CPU payload lifetimes.
template<class Image,class Sampler,size_t N> class FetchKey {
  static_assert(N>0&&N<32);
  template<class T> struct Owner {
    const T* pointer=nullptr;
    std::weak_ptr<const T> owner;
    bool Matches(const std::shared_ptr<const T>& value) const noexcept {
      return pointer==value.get()&&!owner.owner_before(value)&&!value.owner_before(owner);
    }
    void Set(const std::shared_ptr<const T>& value) noexcept {pointer=value.get();owner=value;}
  };
  struct Slot {Owner<Image> image;Owner<Sampler> sampler;};
  std::array<Slot,N> slots_{};
  const void* vertex_=nullptr;
  const void* fragment_=nullptr;
  uint32_t mask_=0;
  bool valid_=false;
 public:
  void Clear() noexcept {
    for(auto bits=mask_;bits;bits&=bits-1)slots_[std::countr_zero(bits)]={};
    mask_=0;valid_=false;vertex_=fragment_=nullptr;
  }
  template<class Fetches> bool Matches(const void* vertex,const void* fragment,
                                     const Fetches& fetches) const noexcept {
    if(!valid_||vertex_!=vertex||fragment_!=fragment)return false;
    for(auto bits=mask_;bits;bits&=bits-1){
      const auto i=std::countr_zero(bits);
      if(!slots_[i].image.Matches(fetches[i].image)||
         !slots_[i].sampler.Matches(fetches[i].sampler))return false;
    }
    return true;
  }
  template<class Fetches> void Remember(const void* vertex,const void* fragment,
                                       uint32_t mask,const Fetches& fetches) noexcept {
    Clear();
    if(mask&~((uint32_t(1)<<N)-1))return;
    for(auto bits=mask;bits;bits&=bits-1){
      const auto i=std::countr_zero(bits);
      slots_[i].image.Set(fetches[i].image);slots_[i].sampler.Set(fetches[i].sampler);
    }
    vertex_=vertex;fragment_=fragment;mask_=mask;valid_=true;
  }
};
} // namespace theft4::p36
