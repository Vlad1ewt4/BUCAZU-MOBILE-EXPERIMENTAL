#pragma once
#include "native_constant_projection.h"
#include "native_masked_constants.h"
#include <memory>
#include <utility>

namespace rex::graphics::gta4_native {
// Worker-owned shader-specific views. Reused payloads are never registered as
// the full contents of a different authoritative constant version. Unknown
// reflection, changed used registers, expired ancestors and long chains miss.
template<class Payload> class NativeMetalConstantProjection {
 public:
  explicit NativeMetalConstantProjection(bool diagnostics=true):diagnostics_(diagnostics){}
  std::shared_ptr<const Payload> Find(uint64_t vertex,uint64_t pixel,size_t bank,
      const std::shared_ptr<const ConstantStateVersion>& version,const NativeConstantUsage& usage) {
    if(!usage.known||bank>=2||!version)return {};
    auto* entry=FindEntry(bank,vertex,pixel,usage.banks[bank]);
    if(!entry)return {};
    auto& e=*entry;
    // Most projection hits reference the identical immutable version. Prove
    // both pointer and control-block identity without a weak-to-strong atomic
    // acquisition or replacing an unchanged weak owner on every draw.
    if(e.version_pointer==version.get()&&!e.version.owner_before(version)&&
       !version.owner_before(e.version)) {
      if(diagnostics_)++hits;
      return e.payload;
    }
    auto previous=e.version.lock();
    if(!CanReuseConstantProjection(previous.get(),version.get(),e.mask))return {};
    if(diagnostics_){++hits;if(previous!=version)++changed_version_hits;}
    e.version=version;e.version_pointer=version.get();return e.payload;
  }
  void Remember(uint64_t vertex,uint64_t pixel,size_t bank,
      const std::shared_ptr<const ConstantStateVersion>& version,const NativeConstantUsage& usage,
      std::shared_ptr<const Payload> payload) {
    if(!usage.known||bank>=2||!version||!payload)return;
    auto& set=entries_[bank][Slot(vertex,pixel)];
    auto* entry=FindEntry(bank,vertex,pixel,usage.banks[bank]);
    if(!entry) {
      for(auto& candidate:set.ways)if(!candidate.payload){entry=&candidate;break;}
    }
    if(!entry){entry=&set.ways[set.next];set.next=(set.next+1)%kWays;}
    *entry={vertex,pixel,usage.banks[bank],version,std::move(payload),version.get()};
  }
  // Replay into a new, zero-initialized ABI prefix covering every known read.
  // Unknown reflection retains the full-bank fallback. The previous host
  // bytes are usable only for this exact shader/mask, and both owners remain
  // alive until Write completes. Sparse payloads never become authoritative
  // guest materializations or enter a cache keyed by the version alone.
  template<class ViewPayload,class CopyGuest>
  uint64_t WriteMasked(uint64_t vertex,uint64_t pixel,size_t bank,
      const std::shared_ptr<const ConstantStateVersion>& version,const NativeConstantUsage& usage,
      std::span<uint8_t> output,ViewPayload&& view_payload,CopyGuest&& copy_guest) const {
    if(!usage.known||bank>=2||!version||output.size()>version->byte_size||
        output.size()<NativeMaskedConstantExtent(usage.banks[bank]))return 0;
    const auto* entry=FindEntry(bank,vertex,pixel,usage.banks[bank]);
    std::shared_ptr<const ConstantStateVersion> previous;
    std::shared_ptr<const Payload> payload;
    std::span<const uint8_t> host;
    if(entry) {
      previous=entry->version.lock();
      if(previous){payload=entry->payload;host=view_payload(*payload);}
    }
    NativeMaskedConstantPlan plan;
    if(!plan.Build(version.get(),usage.banks[bank],previous.get(),host))return 0;
    return plan.Write(output,std::forward<CopyGuest>(copy_guest));
  }
  void Clear(){entries_={};hits=changed_version_hits=0;}
  uint64_t hits=0,changed_version_hits=0;
 private:
  bool diagnostics_;
  // P57: four ways, 128 sets: alternating shader pairs no longer
  // evict each other after every draw. Retained payload cap doubles.
  static constexpr size_t kWays=4,kSets=128;
  static size_t Slot(uint64_t vertex,uint64_t pixel){
    uint64_t h=vertex^(pixel>>7)^(pixel<<57);
    h^=h>>33;h*=0xff51afd7ed558ccdull;h^=h>>33;
    return size_t(h)&(kSets-1);
  }
  struct Entry {
    uint64_t vertex=0,pixel=0;NativeConstantMask mask{};
    std::weak_ptr<const ConstantStateVersion> version;
    std::shared_ptr<const Payload> payload;
    const ConstantStateVersion* version_pointer=nullptr;
  };
  struct Set {std::array<Entry,kWays> ways{};size_t next=0;};
  const Entry* FindEntry(size_t bank,uint64_t vertex,uint64_t pixel,const NativeConstantMask& mask) const {
    const auto& set=entries_[bank][Slot(vertex,pixel)];
    for(const auto& entry:set.ways)
      if(entry.payload&&entry.vertex==vertex&&entry.pixel==pixel&&entry.mask==mask)return &entry;
    return nullptr;
  }
  Entry* FindEntry(size_t bank,uint64_t vertex,uint64_t pixel,const NativeConstantMask& mask) {
    return const_cast<Entry*>(std::as_const(*this).FindEntry(bank,vertex,pixel,mask));
  }
  std::array<std::array<Set,kSets>,2> entries_{};
};
}
