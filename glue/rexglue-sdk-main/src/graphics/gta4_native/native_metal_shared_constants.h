#pragma once
#include <array>
#include <cstdint>
#include <cstddef>
#include <utility>
#include <memory>

namespace rex::graphics::gta4_native {
// Exact inputs to the direct Metal shared bank. Descriptor indices are always
// zero in this backend. Environment identity is checked separately by owner,
// never by its content hash or a reusable raw pointer.
struct NativeMetalSharedConstantKey {
  std::array<int32_t,26> lod_bias{};
  std::array<uint32_t,4> color_info{},clip_plane_bits{};
  uint32_t width=0,height=0,logical_width=0,logical_height=0,samples=0;
  uint32_t booleans=0,alpha_reference_bits=0,alpha_to_mask=0;
  uint32_t color_mask=0,clip_enabled=0,lod_limit_bits=0;
  bool operator==(const NativeMetalSharedConstantKey&) const = default;
};

// P15: bounded worker-local memo for alternating material/shared banks.
// Exact input and owner equality is required; misses do not mutate entries.
// Immutable payloads remain independently owned by accepted draws.
template<class Payload,class Context> class NativeMetalSharedConstantMemo {
 public:
  static constexpr std::size_t kCapacity=8;
  std::shared_ptr<const Payload> Find(const NativeMetalSharedConstantKey& key,
      const std::shared_ptr<const Context>& context) const {
    for(std::size_t offset=0;offset<count_;++offset) {
      const auto& entry=entries_[(next_+kCapacity-1-offset)%kCapacity];
      if(Matches(entry,key,context))return entry.payload;
    }
    return {};
  }
  void Remember(const NativeMetalSharedConstantKey& key,
      const std::shared_ptr<const Context>& context,std::shared_ptr<const Payload> payload) {
    if(!payload)return;
    // Do not leave older duplicate entries behind if a caller replaces a value.
    for(std::size_t offset=0;offset<count_;++offset) {
      auto& entry=entries_[(next_+kCapacity-1-offset)%kCapacity];
      if(Matches(entry,key,context)){entry.payload=std::move(payload);return;}
    }
    entries_[next_]={key,context.get(),context,std::move(payload)};
    next_=(next_+1)%kCapacity;
    if(count_<kCapacity)++count_;
  }
  void Clear(){*this={};}
 private:
  struct Entry {
    NativeMetalSharedConstantKey key{};
    const Context* context_pointer=nullptr;
    std::weak_ptr<const Context> context;
    std::shared_ptr<const Payload> payload;
  };
  static bool Matches(const Entry& entry,const NativeMetalSharedConstantKey& key,
      const std::shared_ptr<const Context>& context) {
    return entry.payload&&entry.context_pointer==context.get()&&
        !entry.context.owner_before(context)&&!context.owner_before(entry.context)&&entry.key==key;
  }
  std::array<Entry,kCapacity> entries_{};
  std::size_t next_=0,count_=0;
};
}
