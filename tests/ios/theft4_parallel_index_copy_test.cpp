#include "../../glue/rexglue-sdk-main/src/graphics/gta4_native/native_parallel_index_copy.h"

#include <atomic>
#include <cassert>
#include <cstring>
#include <stdexcept>
#include <vector>

namespace {
using std::size_t;
using std::uint8_t;

// Independent byte-oriented reference conversion, including trailing bytes.
// The production converter additionally masks high bits of 32-bit indices.
void Convert(uint8_t* out, const uint8_t* in, size_t bytes, bool index32, size_t) {
  const size_t step = index32 ? 4 : 2;
  size_t i = 0;
  for (; bytes - i >= step; i += step) {
    for (size_t j = 0; j < step; ++j) out[i + j] = in[i + step - 1 - j];
    if (index32) out[i + 3] = 0;
  }
  std::memcpy(out + i, in + i, bytes - i);
}
}  // namespace

int main() {
  using namespace native_parallel_index_copy;
  for (bool index32 : {false, true}) {
    for (size_t extra = 0; extra < 68; ++extra) {
      const size_t size = kMinimumBytes + extra;
      std::vector<uint8_t> input(size + 2), expected(size), actual(size + 2, 0xA5);
      for (size_t i = 0; i < input.size(); ++i)
        input[i] = uint8_t((i * 13 + i / 97) & 255);
      Convert(expected.data(), input.data() + 1, size, index32, 0);
      std::atomic<unsigned> calls{0};
      const bool ok = TryCopy(actual.data() + 1, input.data() + 1, size, index32,
          [&](uint8_t* d, const uint8_t* s, size_t n, bool wide, size_t start) {
            assert(s == input.data() + 1 + start);
            assert(d == actual.data() + 1 + start);
            assert(start % (wide ? 4 : 2) == 0);
            ++calls;
            Convert(d, s, n, wide, start);
          });
      assert(ok && calls == 2);
      assert(std::memcmp(actual.data() + 1, expected.data(), size) == 0);
      assert(actual.front() == 0xA5 && actual.back() == 0xA5);
    }
  }
  std::vector<uint8_t> input(kMinimumBytes, 0x11), actual(kMinimumBytes);
  auto never = [](uint8_t*, const uint8_t*, size_t, bool, size_t) { assert(false); };
  assert(!TryCopy(actual.data(), input.data(), kMinimumBytes - 1, false, never));

  std::atomic<unsigned> completed{0};
  auto failing = [&](uint8_t* d, const uint8_t* s, size_t n, bool wide, size_t start) {
    if (start) throw std::runtime_error("worker failure");
    Convert(d, s, n, wide, start);
    ++completed;
  };
  assert(!TryCopy(actual.data(), input.data(), input.size(), false, failing));
  assert(completed == 1);
  Convert(actual.data(), input.data(), input.size(), false, 0);
  assert(actual == input);
}
