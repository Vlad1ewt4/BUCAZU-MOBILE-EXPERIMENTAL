#include "../../glue/rexglue-sdk-main/include/rex/system/function_radix_dispatch.h"
#include <cassert>
#include <iostream>
#include <mutex>
#include <random>
#include <thread>
#include <unordered_map>
using Fn=int();
using Table=rex::runtime::function_radix::Table<Fn>;
int A(){return 1;} int B(){return 2;}
struct Dispatcher {
  Table table;
  std::recursive_mutex lock;
  std::unordered_map<uint32_t,Fn*> map;
  explicit Dispatcher(bool enabled=true,std::size_t budget=16*1024*1024):table(enabled,budget){}
  void Set(uint32_t addr,Fn* f){std::lock_guard guard(lock);Table::Mutation mutation(table);if(f)map[addr]=f;else map.erase(addr);table.Set(addr,f);}
  Fn* Get(uint32_t addr){if(auto* f=table.Find(addr))return f;std::lock_guard guard(lock);auto i=map.find(addr);return i==map.end()?nullptr:i->second;}
};
int main(){
  constexpr uint32_t addr=0x82001000;
  Dispatcher d,other,disabled(false),budget_limited(true,0);
  d.Set(addr,A);other.Set(addr,B);disabled.Set(addr,B);budget_limited.Set(addr,A);
  assert(d.table.Find(addr)==A&&other.table.Find(addr)==B);
  assert(!disabled.table.Find(addr)&&disabled.Get(addr)==B);
  assert(!budget_limited.table.Find(addr)&&budget_limited.Get(addr)==A);
  d.Set(addr+1,B);assert(!d.table.Find(addr+1)&&d.Get(addr+1)==B&&d.Get(addr)==A);
  {
    std::lock_guard guard(d.lock);Table::Mutation mutation(d.table);
    d.Set(addr,B);assert(!d.table.Find(addr)&&d.Get(addr)==B);
    d.Set(addr,A);assert(!d.table.Find(addr)&&d.Get(addr)==A);
  }
  assert(d.table.Find(addr)==A);
  d.Set(addr,nullptr);assert(!d.Get(addr));
  for(uint32_t v:{0u,4u,1020u,1024u,1048572u,1048576u,0xfffffffcu}){d.Set(v,A);assert(d.Get(v)==A);d.Set(v,B);assert(d.Get(v)==B);d.Set(v,nullptr);assert(!d.Get(v));}
  std::mt19937 rng(28);
  for(unsigned i=0;i<100000;++i){auto v=0x82000000u+(rng()%65536u)*4u;Fn* f=i%3==0?nullptr:i%3==1?A:B;d.Set(v,f);assert(d.Get(v)==f);if(auto* hit=d.table.Find(v))assert(hit==f);}
  for(const auto& [v,f]:d.map)assert(d.Get(v)==f);
  std::atomic<unsigned> published{0},observed{0};
  std::thread reader([&]{for(unsigned i=1;i<=20000;++i){while(published.load()<i)std::this_thread::yield();assert(d.Get(addr)==(i%3==0?nullptr:i%3==1?A:B));observed.store(i);}});
  for(unsigned i=1;i<=20000;++i){d.Set(addr,i%3==0?nullptr:i%3==1?A:B);published.store(i);while(observed.load()<i)std::this_thread::yield();}
  reader.join();
  std::cout<<"PASS: exact address boundaries, disabled/limited fallback, nested mutations, 100000 updates, 20000 cross-thread publications\n";
}
