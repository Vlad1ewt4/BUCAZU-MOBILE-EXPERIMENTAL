#include "../../glue/rexglue-sdk-main/src/graphics/gta4_native/native_metal_thermal_gate.h"

#include <cassert>
#include <chrono>

int main() {
  using namespace std::chrono;
  using native_metal_thermal_gate::Gate;
  Gate gate;
  const Gate::Clock::time_point start{};
  unsigned state = 0;
  unsigned polls = 0;
  const auto read = [&] { ++polls; return state; };
  assert(gate.Allows(start, read));
  for (int i = 1; i < 1000; ++i)
    assert(gate.Allows(start + milliseconds(i), read));
  assert(polls == 1);
  state = 1;
  assert(gate.Allows(start + seconds(1), read));
  state = 2;
  assert(!gate.Allows(start + seconds(2), read));
  assert(gate.last_state() == 2);
  state = 3;
  assert(!gate.Allows(start + seconds(3), read));
  state = 0;
  assert(!gate.Allows(start + seconds(4), read));
  assert(!gate.Allows(start + seconds(13), read));
  state = 2;
  assert(!gate.Allows(start + seconds(14), read));
  state = 1;
  for (int i = 15; i < 25; ++i)
    assert(!gate.Allows(start + seconds(i), read));
  assert(gate.Allows(start + seconds(25), read));
  assert(gate.Allows(start + seconds(25) + milliseconds(50), read));
  state = 3;
  assert(!gate.Allows(start + seconds(26), read));
  Gate initially_hot;
  assert(!initially_hot.Allows(start, read));
  assert(!initially_hot.allowed());
  return 0;
}
