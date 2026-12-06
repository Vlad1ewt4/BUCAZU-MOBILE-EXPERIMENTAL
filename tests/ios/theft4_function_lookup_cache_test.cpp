#include "../../glue/rexglue-sdk-main/src/system/function_lookup_cache.h"

#include <cassert>
#include <iostream>
#include <mutex>
#include <thread>
#include <unordered_map>

namespace {
using namespace rex::runtime::function_lookup;
using Fn = int();
int First() { return 1; }
int Second() { return 2; }
struct Table {
  std::recursive_mutex mutex;
  std::atomic<uint64_t> epoch{NewEpoch()};
  std::unordered_map<uint32_t, Fn*> entries;

  Fn* Get(uint32_t address) {
    static thread_local Cache<Fn> cache;
    if (auto* fn = cache.Find(address, epoch.load(std::memory_order_acquire))) return fn;
    std::lock_guard lock(mutex);
    auto it = entries.find(address);
    if (it == entries.end()) return nullptr;
    cache.Remember(address, epoch.load(std::memory_order_relaxed), it->second);
    return it->second;
  }
  void Set(uint32_t address, Fn* fn) {
    std::lock_guard lock(mutex);
    Mutation change(epoch);
    entries[address] = fn;
  }
  void Erase(uint32_t address) {
    std::lock_guard lock(mutex);
    Mutation change(epoch);
    entries.erase(address);
  }
};
}

int main() {
  constexpr uint32_t address = 0x82001000;
  Table a, b;
  a.Set(address, First);
  b.Set(address, Second);
  for (unsigned i = 0; i < 10000; ++i) {
    assert(a.Get(address) == First);
    assert(b.Get(address) == Second);
  }
  a.Set(address, Second);
  assert(a.Get(address) == Second);
  a.Erase(address);
  assert(!a.Get(address));
  a.Set(address, First);
  assert(a.Get(address) == First);
  {
    std::lock_guard lock(a.mutex);
    Mutation outer(a.epoch);
    assert(a.epoch.load() == 0);
    a.Set(address, Second);
    assert(a.epoch.load() == 0 && a.Get(address) == Second);
    a.Set(address, First);
    assert(a.epoch.load() == 0 && a.Get(address) == First);
  }
  assert(a.Get(address) == First);
  // Force collisions and ensure neither the address nor the generation aliases.
  Cache<Fn> cache;
  cache.Remember(0, 1, First);
  cache.Remember(0x10000, 1, Second);
  assert(!cache.Find(0, 1));
  assert(cache.Find(0x10000, 1) == Second);
  assert(!cache.Find(0x10000, 2));
  assert(!cache.Find(0x10000, 0));

  // Reader warms its own TLS cache, then observes each published update.
  std::atomic<unsigned> published{0}, observed{0};
  constexpr unsigned rounds = 20000;
  std::thread reader([&] {
    for (unsigned i = 1; i <= rounds; ++i) {
      while (published.load(std::memory_order_acquire) < i) std::this_thread::yield();
      assert(a.Get(address) == (i % 3 == 0 ? nullptr : i % 3 == 1 ? First : Second));
      observed.store(i, std::memory_order_release);
    }
  });
  for (unsigned i = 1; i <= rounds; ++i) {
    if (i % 3 == 0) a.Erase(address);
    else a.Set(address, i % 3 == 1 ? First : Second);
    published.store(i, std::memory_order_release);
    while (observed.load(std::memory_order_acquire) < i) std::this_thread::yield();
  }
  reader.join();
  std::cout << "PASS: exact keys, independent epochs, nested mutations, "
               "replacement/removal, and 20000 cross-thread updates\n";
}
