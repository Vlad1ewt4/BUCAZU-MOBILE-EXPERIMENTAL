#include "native_metal_image_memo.h"
#include "theft4_render_plan.h"
#include <cassert>
#include <iostream>

int main() {
  using namespace theft4::render;
  using Memo = rex::graphics::gta4_native::NativeMetalImageMemo<Image>;
  Memo memo;
  auto bytes = std::make_shared<Bytes>();
  bytes->generation = 7;
  bytes->conversion = {1, 4, 4, 1};
  bytes->value.assign(16, 0x5a);
  auto image = std::make_shared<Image>();
  image->source = bytes;
  image->format = Format::ASTC4x4;
  image->width = image->height = 4;
  image->mips.push_back({0,0,4,4,1,16,16,0,16});
  Image candidate = *image;
  candidate.source.reset();
  const auto conversion = bytes->conversion;
  assert(!memo.Find(42,candidate,bytes->value,conversion));
  memo.Remember(42,image);
  assert(memo.Find(42,candidate,bytes->value,conversion) == image);
  assert(!memo.Find(43,candidate,bytes->value,conversion));
  auto altered = bytes->value; altered[15] ^= 1;
  assert(!memo.Find(42,candidate,altered,conversion));
  auto different = candidate; different.format = Format::ASTC4x4Srgb;
  assert(!memo.Find(42,different,bytes->value,conversion));
  different = candidate; different.swizzle[0] = Swizzle::Blue;
  assert(!memo.Find(42,different,bytes->value,conversion));
  different = candidate; different.mips[0].row_bytes = 32;
  assert(!memo.Find(42,different,bytes->value,conversion));
  different = candidate; different.layers = 2;
  assert(!memo.Find(42,different,bytes->value,conversion));
  auto other_conversion = conversion; ++other_conversion[0];
  assert(!memo.Find(42,candidate,bytes->value,other_conversion));
  auto large = std::vector<uint8_t>(Memo::kMaxBytes+1);
  assert(!memo.Find(42,candidate,large,conversion));
  bytes->shared_value = std::make_shared<const std::vector<uint8_t>>(std::move(bytes->value));
  memo.Remember(43,image);
  assert(memo.Find(43,candidate,bytes->Data(),conversion) == image);
  assert(!memo.Find(43,candidate,altered,conversion));
  std::weak_ptr<const Image> observer = image;
  image.reset();
  assert(observer.expired());
  assert(!memo.Find(42,candidate,bytes->Data(),conversion));
  assert(memo.Hits() == 2);
  std::cout << "P05 image memo tests passed\n";
}
