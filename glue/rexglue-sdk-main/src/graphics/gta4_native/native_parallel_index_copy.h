#pragma once

#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <thread>

namespace native_parallel_index_copy {

// One optional helper, with disjoint destination ranges and no additional
// payload allocation. The caller must retain both buffers until this returns.
// A failed launch or worker exception leaves the caller free to redo the copy.
inline constexpr std::size_t kMinimumBytes = 512 * 1024;

namespace detail {
// One lazily constructed worker per calling thread. No queue, no detached
// work, and no per-copy thread creation. The job pointer is borrowed only
// until RunPair returns. Both halves finish even when either callback throws.
class CopyWorker {
 public:
  CopyWorker() : worker_([this] { Loop(); }) {}
  CopyWorker(const CopyWorker&) = delete;
  CopyWorker& operator=(const CopyWorker&) = delete;
  ~CopyWorker() {
    {
      std::lock_guard lock(mutex_);
      stop_ = true;
    }
    wake_.notify_one();
    worker_.join();
  }

  template<class Helper, class Caller>
  bool RunPair(Helper& helper, Caller& caller) {
    {
      std::lock_guard lock(mutex_);
      if (busy_) return false;
      busy_ = true;
      failed_ = false;
      job_ = &helper;
      invoke_ = [](void* job) { (*static_cast<Helper*>(job))(); };
    }
    wake_.notify_one();
    bool caller_failed = false;
    try {
      caller();
    } catch (...) {
      caller_failed = true;
    }
    std::unique_lock lock(mutex_);
    done_.wait(lock, [this] { return job_ == nullptr; });
    const bool ok = !failed_ && !caller_failed;
    busy_ = false;
    return ok;
  }

 private:
  void Loop() {
    std::unique_lock lock(mutex_);
    for (;;) {
      wake_.wait(lock, [this] { return stop_ || job_ != nullptr; });
      if (stop_) return;
      void* job = job_;
      auto invoke = invoke_;
      lock.unlock();
      bool failed = false;
      try {
        invoke(job);
      } catch (...) {
        failed = true;
      }
      lock.lock();
      failed_ = failed;
      job_ = nullptr;
      done_.notify_one();
    }
  }

  std::mutex mutex_;
  std::condition_variable wake_, done_;
  void* job_ = nullptr;
  void (*invoke_)(void*) = nullptr;
  bool stop_ = false, busy_ = false, failed_ = false;
  // Must be last: the thread can use all preceding members immediately.
  std::thread worker_;
};

inline CopyWorker& Worker() {
  static thread_local CopyWorker worker;
  return worker;
}
}  // namespace detail

template <typename Copy>
bool TryCopy(std::uint8_t* destination, const std::uint8_t* source,
             std::size_t size, bool index32, Copy copy) {
  if (size < kMinimumBytes) return false;
  // A cache-line-sized split is also aligned to both index element sizes.
  const std::size_t split = (size / 2) & ~std::size_t(63);
  try {
    auto& worker = detail::Worker();
    // Preserve the original separate callback copies for each half.
    auto helper = [=] {
      copy(destination + split, source + split, size - split, index32, split);
    };
    auto caller = [&] {
      copy(destination, source, split, index32, 0);
    };
    return worker.RunPair(helper, caller);
  } catch (...) {
    // Worker construction or callback setup failed before dispatch.
    // Callback exceptions after dispatch are joined inside RunPair.
    return false;
  }
}

}  // namespace native_parallel_index_copy
