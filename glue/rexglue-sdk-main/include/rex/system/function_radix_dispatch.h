#pragma once
#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <new>

namespace rex::runtime::function_radix {
// Positive-only, sparse mirror of the authoritative dispatcher map. Writers
// hold the existing recursive dispatch lock. Nodes are never reclaimed while
// the dispatcher lives, so readers never dereference freed radix storage.
template<class Function>
class Table {
  struct Leaf { std::array<std::atomic<Function*>,256> functions{}; };
  struct Middle { std::array<std::atomic<Leaf*>,1024> leaves{}; };
  std::array<std::atomic<Middle*>,4096> roots_{};
  std::atomic<uint64_t> sequence_{0};
  const bool enabled_;
  const std::size_t budget_;
  std::size_t bytes_=0,depth_=0; // writer-only, under dispatch lock
  template<class Node> Node* Ensure(std::atomic<Node*>& link,bool create) noexcept {
    auto* node=link.load();
    if(node||!create||bytes_>budget_||sizeof(Node)>budget_-bytes_)return node;
    node=new(std::nothrow) Node{};
    if(node){bytes_+=sizeof(Node);link.store(node);}
    return node;
  }
  void Begin() noexcept {if(enabled_&&depth_++==0)sequence_.fetch_add(1);}
  void End() noexcept {if(enabled_&&--depth_==0)sequence_.fetch_add(1);}
 public:
  explicit Table(bool enabled=true,std::size_t budget=16*1024*1024) noexcept
      :enabled_(enabled),budget_(budget){}
  Table(const Table&)=delete;
  Table& operator=(const Table&)=delete;
  ~Table(){ // caller has stopped all dispatcher users before destruction
    for(auto& root:roots_)if(auto* m=root.load()){
      for(auto& leaf:m->leaves)delete leaf.load();
      delete m;
    }
  }
  class Mutation {
    Table& table_;
   public:
    explicit Mutation(Table& t) noexcept:table_(t){table_.Begin();}
    ~Mutation(){table_.End();}
    Mutation(const Mutation&)=delete;
    Mutation& operator=(const Mutation&)=delete;
  };
  // All mirror mutations occur within a Mutation while holding the writer lock.
  // Missing pages, allocation pressure and unaligned addresses fall back to the map.
  void Set(uint32_t address,Function* fn) noexcept {
    if(!enabled_||(address&3u))return;
    auto* middle=Ensure(roots_[address>>20],fn!=nullptr);
    if(!middle)return;
    auto* leaf=Ensure(middle->leaves[(address>>10)&1023u],fn!=nullptr);
    if(leaf)leaf->functions[(address>>2)&255u].store(fn);
  }
  Function* Find(uint32_t address) const noexcept {
    if(!enabled_||(address&3u))return nullptr;
    // Seq-cst operations give a single order for both sequence and pointer
    // publication. An odd or changed sequence forces authoritative locked lookup.
    const auto before=sequence_.load();
    if(before&1u)return nullptr;
    const auto* middle=roots_[address>>20].load();
    if(!middle)return nullptr;
    const auto* leaf=middle->leaves[(address>>10)&1023u].load();
    if(!leaf)return nullptr;
    auto* fn=leaf->functions[(address>>2)&255u].load();
    return fn&&sequence_.load()==before?fn:nullptr;
  }
};
}  // namespace rex::runtime::function_radix
