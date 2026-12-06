#pragma once

#include <chrono>
#include <cstdint>

namespace native_metal_thermal_gate {

// Thread-confined admission policy for optional work. Apple's thermal states
// are nominal (0), fair (1), serious (2), and critical (3).
// Poll at most once a second, and require a sustained cool interval before
// admitting new optional jobs. Mandatory work always uses the original path.
class Gate {
 public:
  using Clock = std::chrono::steady_clock;

  template <typename ReadState>
  bool Allows(Clock::time_point now, ReadState read_state) {
    if (initialized_ && now < next_poll_) return allowed_;
    initialized_ = true;
    next_poll_ = now + std::chrono::seconds(1);
    last_state_ = static_cast<std::uint32_t>(read_state());
    if (last_state_ >= 2) {
      allowed_ = false;
      cooling_ = false;
    } else if (!allowed_) {
      if (!cooling_) {
        cooling_ = true;
        cool_since_ = now;
      }
      if (now - cool_since_ >= std::chrono::seconds(10)) {
        allowed_ = true;
        cooling_ = false;
      }
    }
    return allowed_;
  }

  bool allowed() const { return allowed_; }
  std::uint32_t last_state() const { return last_state_; }

 private:
  Clock::time_point next_poll_{};
  Clock::time_point cool_since_{};
  std::uint32_t last_state_ = 0;
  bool initialized_ = false;
  bool cooling_ = false;
  bool allowed_ = true;
};

}  // namespace native_metal_thermal_gate
