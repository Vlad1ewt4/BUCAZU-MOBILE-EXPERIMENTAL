#include "../../glue/rexglue-sdk-main/src/graphics/gta4_native/native_parallel_index_copy.h"

#include <atomic>
#include <cassert>
#include <cstring>
#include <stdexcept>
#include <thread>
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
  std::thread::id helper_id;
  const auto caller_id = std::this_thread::get_id();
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
            if (start) {
              const auto id = std::this_thread::get_id();
              assert(id != caller_id);
              if (helper_id == std::thread::id{}) helper_id = id;
              else assert(helper_id == id);
            }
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

  // A caller-side failure must still join the helper before returning.
  std::atomic<bool> helper_finished{false};
  assert(!TryCopy(actual.data(), input.data(), input.size(), false,
      [&](uint8_t* d, const uint8_t* s, size_t n, bool wide, size_t start) {
        if (!start) throw std::runtime_error("caller failure");
        Convert(d, s, n, wide, start);
        helper_finished = true;
      }));
  assert(helper_finished);
  assert(TryCopy(actual.data(), input.data(), input.size(), false,
      [&](uint8_t* d, const uint8_t* s, size_t n, bool wide, size_t start) {
        if (start) assert(std::this_thread::get_id() == helper_id);
        Convert(d, s, n, wide, start);
      }));
  assert(actual == input);

  // Independent renderer lifetimes: each caller owns its helper and joins it
  // on thread exit. Neither caller can observe another caller's stack job.
  auto independent = [] {
    std::vector<uint8_t> source(kMinimumBytes + 3, 0x27), expected(source.size()), result(source.size());
    Convert(expected.data(), source.data(), source.size(), true, 0);
    for (int i = 0; i < 16; ++i) {
      assert(TryCopy(result.data(), source.data(), source.size(), true, Convert));
      assert(result == expected);
    }
  };
  std::thread first(independent), second(independent);
  first.join();
  second.join();
}
