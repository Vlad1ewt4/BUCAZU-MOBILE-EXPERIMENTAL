#pragma once
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif

namespace rex::graphics::gta4_native {
// Each wait predicate still belongs to the same render mutex. Only the
// notification channels differ. The legacy route uses one CV for all roles.
class NativeP37QueueSignals {
 public:
  explicit NativeP37QueueSignals(bool split = DefaultEnabled()) : split_(split) {}
  bool split() const noexcept { return split_; }
  std::condition_variable& Producer() noexcept { return split_ ? producer_ : lifecycle_; }
  std::condition_variable& Worker() noexcept { return split_ ? worker_ : lifecycle_; }
  std::condition_variable& Lifecycle() noexcept { return lifecycle_; }
  void NotifyWorker() noexcept { Worker().notify_one(); }
  void NotifyProducer() noexcept { Producer().notify_all(); }
  void NotifyAll() noexcept {
    lifecycle_.notify_all();
    if (split_) { producer_.notify_all(); worker_.notify_all(); }
  }
 private:
  static bool DefaultEnabled() noexcept {
#if defined(__APPLE__) && TARGET_OS_IPHONE
    const char* v = std::getenv("THEFT4_P37_QUEUE_SIGNALS");
    return !v || std::strcmp(v,"0") != 0;
#else
    return false;
#endif
  }
  const bool split_;
  std::condition_variable lifecycle_, producer_, worker_;
};
} // namespace rex::graphics::gta4_native
