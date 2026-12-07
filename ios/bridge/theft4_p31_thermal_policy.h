#pragma once
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cstring>

namespace theft4 {
// Worker-local policy. Escalate on the next poll; require ten continuous
// seconds below the current tier before relaxing it. Never changes game time.
class P31ThermalPolicy {
 public:
  using Clock=std::chrono::steady_clock;
  template<class Read> unsigned Update(Clock::time_point now,Read read) {
    if(initialized_&&now<next_)return effective_;
    initialized_=true;next_=now+std::chrono::seconds(1);
    const unsigned state=static_cast<unsigned>(read());
    const unsigned tier=state>=3?3:state>=2?2:0;
    if(tier>=effective_){effective_=tier;cooling_=false;}
    else {
      if(!cooling_||tier!=candidate_){cooling_=true;candidate_=tier;since_=now;}
      if(now-since_>=std::chrono::seconds(10)){effective_=tier;cooling_=false;}
    }
    return effective_;
  }
  static constexpr std::size_t MinimumDraws(unsigned tier) noexcept {return tier>=3?20001:tier>=2?2048:512;}
  static constexpr bool DetailedCounters(unsigned tier) noexcept {return tier<2;}
 private:
  Clock::time_point next_{},since_{};
  unsigned effective_=0,candidate_=0;
  bool initialized_=false,cooling_=false;
};
inline bool P31Enabled(){
  static const bool on=[] {const auto* v=std::getenv("THEFT4_P31_THERMAL_POLICY");return !v||std::strcmp(v,"0")!=0;}();
  return on;
}
}
#ifdef __OBJC__
#import <Foundation/Foundation.h>
namespace theft4 {
inline unsigned P31EffectiveThermalTier(){
  if(!P31Enabled())return 0;
  static thread_local P31ThermalPolicy policy;
  return policy.Update(P31ThermalPolicy::Clock::now(),[] {return NSProcessInfo.processInfo.thermalState;});
}
inline bool P31DetailedCountersAllowed(unsigned tier){
  static const bool override_hot=[] {const auto* v=std::getenv("THEFT4_P31_ALLOW_HOT_GPU_PROFILE");return v&&std::strcmp(v,"1")==0;}();
  return override_hot||P31ThermalPolicy::DetailedCounters(tier);
}
}
#endif
