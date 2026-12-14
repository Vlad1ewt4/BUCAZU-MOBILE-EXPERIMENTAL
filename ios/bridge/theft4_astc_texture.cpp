#include "theft4_astc_texture.h"

#include <astcenc.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <limits>
#include <list>
#include <iterator>
#ifdef __APPLE__
#include <sys/stat.h>
#endif
#include <memory>
#include <mutex>
#include <sstream>
#include <thread>
#include <unordered_set>
#include <unordered_map>

namespace theft4::astc {
namespace {

constexpr size_t kMaxMipCount = 128;
constexpr size_t kMaxMipBytes = 64u * 1024u * 1024u;
constexpr size_t kMaxTextureBytes = 256u * 1024u * 1024u;
constexpr uint64_t kMaxCacheBytes = 1024ull * 1024ull * 1024ull;
constexpr uint64_t kMaximumPreparationBudget = 16ull * 1024ull * 1024ull * 1024ull;
constexpr uint64_t kMinimumFreeBytes = 256ull * 1024ull * 1024ull;
constexpr std::array<char, 8> kMagic{'T', '4', 'A', 'S', 'T', 'C', '0', '1'};

struct CacheHeader {
  char magic[8];
  uint32_t schema = 1;
  uint32_t source_format = 0;
  uint64_t source_hash = 0;
  uint32_t width = 0;
  uint32_t height = 0;
  uint32_t mip_count = 0;
  uint32_t reserved = 0;
  uint64_t payload_size = 0;
  uint64_t payload_checksum = 0;
};

struct CacheMip {
  uint32_t level;
  uint32_t width;
  uint32_t height;
  uint32_t base_array_layer;
  uint64_t offset;
  uint64_t size;
};

struct CacheUsage { uint64_t bytes = 0; uint64_t budget = kMaxCacheBytes; bool valid = false; };
std::mutex cache_mutex;
std::unordered_map<std::string, CacheUsage> cache_usage;

CacheUsage& CacheAccounting(const std::filesystem::path& directory) {
  auto& usage = cache_usage[directory.string()];
  if (usage.valid) return usage;
  usage.bytes = 0; usage.budget = kMaxCacheBytes;
  uint64_t saved_budget = 0;
  std::ifstream budget_file(directory.parent_path() / "cache-budget.txt");
  if (budget_file >> saved_budget && saved_budget >= kMaxCacheBytes &&
      saved_budget <= kMaximumPreparationBudget) usage.budget = saved_budget;
  std::error_code ec;
  for (const auto& entry : std::filesystem::directory_iterator(directory, ec)) {
    if (ec) break;
    if (entry.is_regular_file(ec)) usage.bytes += entry.file_size(ec);
    if (ec) break;
  }
  usage.valid = !ec;
  return usage;
}

void SetError(std::string* error, const char* message) {
  if (error) *error = message;
}

uint64_t Checksum(std::span<const uint8_t> bytes) {
  uint64_t hash = 14695981039346656037ull;
  for (uint8_t byte : bytes) hash = (hash ^ byte) * 1099511628211ull;
  return hash;
}

std::string CacheKey(const Input& input) {
  std::ostringstream out;
  out << std::hex << std::setfill('0') << std::setw(16) << input.content_hash
      << '-' << uint32_t(input.format) << '-' << std::dec << input.width << 'x'
      << input.height << '-' << input.mips.size();
  return out.str();
}

bool ValidInput(const Input& input, std::string* error) {
  if (input.format != BcFormat::kBc1 && input.format != BcFormat::kBc2 &&
      input.format != BcFormat::kBc3) {
    SetError(error, "Only BC1, BC2, and BC3 are supported.");
    return false;
  }
  if (!input.width || !input.height || input.mips.empty() || input.mips.size() > kMaxMipCount ||
      input.payload.empty() || input.payload.size() > kMaxTextureBytes) {
    SetError(error, "Texture dimensions or payload are outside the preparation limit.");
    return false;
  }
  const uint32_t block_bytes = input.format == BcFormat::kBc1 ? 8 : 16;
  for (const Mip& mip : input.mips) {
    if (!mip.width || !mip.height || !mip.depth || mip.width > 8192 ||
        mip.height > 8192 || mip.depth > 256 || mip.layer_count != 1 ||
        uint64_t(mip.width) * mip.height * mip.depth * 4 > kMaxMipBytes ||
        mip.payload_offset > input.payload.size() ||
        mip.payload_size > input.payload.size() - mip.payload_offset) {
      SetError(error, "Unsupported mip layout or size.");
      return false;
    }
    const uint32_t block_width = (mip.width + 3) / 4;
    const uint32_t block_height = (mip.height + 3) / 4;
    const uint32_t row_blocks = mip.buffer_row_length
                                    ? mip.buffer_row_length / 4
                                    : block_width;
    const uint32_t rows_per_slice = mip.buffer_image_height
                                        ? mip.buffer_image_height / 4
                                        : block_height;
    const uint64_t last_block_end =
        (uint64_t(mip.depth - 1) * rows_per_slice * row_blocks +
         uint64_t(block_height - 1) * row_blocks + block_width) * block_bytes;
    if (row_blocks < block_width || rows_per_slice < block_height ||
        last_block_end > mip.payload_size) {
      SetError(error, "BC mip payload is shorter than its declared row layout.");
      return false;
    }
  }
  return true;
}

std::array<uint8_t, 3> Rgb565(uint16_t value) {
  const uint32_t r = (value >> 11) & 31;
  const uint32_t g = (value >> 5) & 63;
  const uint32_t b = value & 31;
  return {uint8_t((r << 3) | (r >> 2)), uint8_t((g << 2) | (g >> 4)),
          uint8_t((b << 3) | (b >> 2))};
}

void DecodeBlock(const uint8_t* block, BcFormat format, uint8_t* rgba,
                 uint32_t width, uint32_t height, uint32_t x0, uint32_t y0) {
  const uint8_t* color = block + (format == BcFormat::kBc1 ? 0 : 8);
  const uint16_t c0 = uint16_t(color[0]) | (uint16_t(color[1]) << 8);
  const uint16_t c1 = uint16_t(color[2]) | (uint16_t(color[3]) << 8);
  const auto a = Rgb565(c0);
  const auto b = Rgb565(c1);
  const bool transparent = format == BcFormat::kBc1 && c0 <= c1;
  std::array<std::array<uint8_t, 4>, 4> palette{};
  for (uint32_t component = 0; component < 3; ++component) {
    palette[0][component] = a[component];
    palette[1][component] = b[component];
    if (transparent) {
      palette[2][component] = uint8_t((uint32_t(a[component]) + b[component]) / 2);
      palette[3][component] = 0;
    } else {
      palette[2][component] = uint8_t((2u * a[component] + b[component]) / 3);
      palette[3][component] = uint8_t((a[component] + 2u * b[component]) / 3);
    }
  }
  palette[0][3] = palette[1][3] = palette[2][3] = 255;
  palette[3][3] = transparent ? 0 : 255;
  const uint32_t color_indices = uint32_t(color[4]) | (uint32_t(color[5]) << 8) |
                                 (uint32_t(color[6]) << 16) | (uint32_t(color[7]) << 24);
  std::array<uint8_t, 8> alpha_palette{};
  uint64_t alpha_indices = 0;
  if (format == BcFormat::kBc3) {
    alpha_palette[0] = block[0];
    alpha_palette[1] = block[1];
    if (block[0] > block[1]) {
      for (uint32_t i = 2; i < 8; ++i)
        alpha_palette[i] = uint8_t(((8 - i) * uint32_t(block[0]) +
                                    (i - 1) * uint32_t(block[1])) / 7);
    } else {
      for (uint32_t i = 2; i < 6; ++i)
        alpha_palette[i] = uint8_t(((6 - i) * uint32_t(block[0]) +
                                    (i - 1) * uint32_t(block[1])) / 5);
      alpha_palette[6] = 0;
      alpha_palette[7] = 255;
    }
    for (uint32_t i = 0; i < 6; ++i) alpha_indices |= uint64_t(block[2 + i]) << (8 * i);
  }
  uint64_t bc2_alpha = 0;
  if (format == BcFormat::kBc2) {
    for (uint32_t i = 0; i < 8; ++i) bc2_alpha |= uint64_t(block[i]) << (8 * i);
  }
  for (uint32_t py = 0; py < 4; ++py) {
    for (uint32_t px = 0; px < 4; ++px) {
      const uint32_t x = x0 + px, y = y0 + py, index = py * 4 + px;
      if (x >= width || y >= height) continue;
      const auto& selected = palette[(color_indices >> (2 * index)) & 3];
      uint8_t* destination = rgba + (size_t(y) * width + x) * 4;
      std::memcpy(destination, selected.data(), 4);
      if (format == BcFormat::kBc2) destination[3] = uint8_t(((bc2_alpha >> (4 * index)) & 15) * 17);
      if (format == BcFormat::kBc3) destination[3] = alpha_palette[(alpha_indices >> (3 * index)) & 7];
    }
  }
}

size_t DecodedMipBytes(const Mip& mip) {
  return size_t(mip.width) * mip.height * mip.depth * 4;
}

size_t EncodedMipBytes(const Mip& mip) {
  return size_t((mip.width + 3) / 4) * ((mip.height + 3) / 4) * 16;
}

// Call after ValidInput. Every pixel covered by the declared extent is written.
void DecodeMip(const Input& input, const Mip& mip, uint8_t* rgba) {
  const uint32_t block_bytes = input.format == BcFormat::kBc1 ? 8 : 16;
  const uint32_t block_width = (mip.width + 3) / 4;
  const uint32_t block_height = (mip.height + 3) / 4;
  const uint32_t row_blocks = mip.buffer_row_length ? mip.buffer_row_length / 4 : block_width;
  const uint32_t rows_per_slice = mip.buffer_image_height
                                      ? mip.buffer_image_height / 4 : block_height;
  const uint8_t* source = input.payload.data() + mip.payload_offset;
  for (uint32_t z = 0; z < mip.depth; ++z) {
    uint8_t* destination = rgba + size_t(z) * mip.width * mip.height * 4;
    for (uint32_t by = 0; by < block_height; ++by) {
      for (uint32_t bx = 0; bx < block_width; ++bx) {
        const size_t block_index =
            (size_t(z) * rows_per_slice + by) * row_blocks + bx;
        DecodeBlock(source + block_index * block_bytes, input.format,
                    destination, mip.width, mip.height, bx * 4, by * 4);
      }
    }
  }
}

bool AllocatePayload(const Input& input, Prepared& candidate, std::string* error) {
  const bool astc = candidate.format == OutputFormat::kAstc4x4;
  size_t offset = 0;
  candidate.mips.reserve(input.mips.size());
  for (Mip mip : input.mips) {
    const auto bytes = astc ? EncodedMipBytes(mip) : DecodedMipBytes(mip);
    if (bytes > kMaxMipBytes || bytes > kMaxTextureBytes - offset) {
      SetError(error, astc ? "ASTC texture exceeds the preparation limit."
                           : "Decoded texture exceeds the memory limit.");
      return false;
    }
    mip.buffer_row_length = 0;
    mip.buffer_image_height = 0;
    mip.payload_offset = offset;
    mip.payload_size = bytes;
    candidate.mips.push_back(mip);
    offset += bytes;
  }
  candidate.payload.resize(offset);
  return true;
}

using EncoderContext = std::unique_ptr<astcenc_context, decltype(&astcenc_context_free)>;

bool EnsureEncoder(EncoderContext& encoder, std::string* error) {
  if (encoder) return true;
  astcenc_config config{};
  if (astcenc_config_init(ASTCENC_PRF_LDR, 4, 4, 1, ASTCENC_PRE_FAST, 0, &config) !=
      ASTCENC_SUCCESS) {
    SetError(error, "ASTC encoder configuration failed.");
    return false;
  }
  astcenc_context* context = nullptr;
  const auto result = astcenc_context_alloc(&config, 1, &context);
  EncoderContext candidate{context, astcenc_context_free};
  if (result != ASTCENC_SUCCESS || !candidate) {
    SetError(error, "ASTC encoder allocation failed.");
    return false;
  }
  encoder = std::move(candidate);
  return true;
}

// A hit must still refer to the same on-disk generation. Never hold the
// index lock while reading storage, encoding blocks or submitting uploads.
struct FileStamp {
#ifdef __APPLE__
  dev_t device;
  ino_t inode;
  off_t bytes;
  time_t modified, changed;
  long modified_ns, changed_ns;
#else
  uintmax_t bytes;
  std::filesystem::file_time_type modified;
#endif
  bool operator==(const FileStamp&) const = default;
};

bool Stamp(const std::filesystem::path& path, FileStamp& stamp) {
#ifdef __APPLE__
  struct stat s{};
  if (::stat(path.c_str(), &s) || !S_ISREG(s.st_mode)) return false;
  stamp = {s.st_dev, s.st_ino, s.st_size, s.st_mtimespec.tv_sec, s.st_ctimespec.tv_sec,
           s.st_mtimespec.tv_nsec, s.st_ctimespec.tv_nsec};
#else
  std::error_code ec;
  stamp.bytes = std::filesystem::file_size(path, ec);
  if (ec) return false;
  stamp.modified = std::filesystem::last_write_time(path, ec);
  if (ec) return false;
#endif
  return true;
}

class UploadCache {
  static constexpr size_t kBudget = 16u << 20, kEntries = 512, kMaxUpload = 1u << 20;
  struct Entry {
    std::filesystem::path path;
    FileStamp stamp;
    std::vector<Mip> layout;
    std::shared_ptr<const Prepared> data;
    size_t charge;
  };
  std::mutex mutex;
  std::list<Entry> entries;
  std::unordered_map<std::filesystem::path, std::list<Entry>::iterator> index;
  size_t used = 0;
  size_t budget = kBudget;

  void Erase(std::list<Entry>::iterator it) {
    used -= it->charge;
    index.erase(it->path);
    entries.erase(it);
  }

 public:
  std::shared_ptr<const Prepared> Find(const std::filesystem::path& path,
                                      const FileStamp& stamp, const Input& input) {
    std::lock_guard lock(mutex);
    auto hit = index.find(path);
    if (hit == index.end()) return {};
    auto it = hit->second;
    if (it->stamp != stamp ||
        !std::equal(it->layout.begin(), it->layout.end(), input.mips.begin(), input.mips.end())) {
      Erase(it);
      return {};
    }
    entries.splice(entries.begin(), entries, it);
    return it->data;
  }

  std::shared_ptr<const Prepared> Store(const std::filesystem::path& path,
                                       const FileStamp& stamp, const Input& input, Prepared& data) {
    if (data.payload.capacity() > kMaxUpload) return {};
    const size_t charge = sizeof(Entry) + sizeof(Prepared) + 256 + data.payload.capacity() +
        (data.mips.capacity() + input.mips.size()) * sizeof(Mip) +
        2 * path.native().size() * sizeof(std::filesystem::path::value_type);
    if (charge > kBudget) return {};
    auto owner = std::make_shared<const Prepared>(std::move(data));
    Entry entry{path, stamp, {input.mips.begin(), input.mips.end()}, owner, charge};
    std::lock_guard lock(mutex);
    if (auto hit = index.find(path); hit != index.end()) Erase(hit->second);
    if (charge > budget) return owner;
    while (entries.size() >= kEntries || used + charge > budget) Erase(std::prev(entries.end()));
    entries.push_front(std::move(entry));
    index.emplace(path, entries.begin());
    used += charge;
    return owner;
  }

  void Clear(bool pressure = false) {
    std::lock_guard lock(mutex);
    if (pressure) budget = 4u << 20;
    index.clear();
    entries.clear();
    used = 0;
  }
};
UploadCache uploads;

bool ReadCache(const std::filesystem::path& path, const Input& input, Prepared& output,
               bool regular_file_known = false) {
  std::error_code ec;
  if (!regular_file_known && !std::filesystem::is_regular_file(path, ec)) return false;
  // Validate the size of the file we actually opened. A concurrent cache
  // writer can replace the pathname while this handle still reads the old file.
  std::ifstream file(path, std::ios::binary | std::ios::ate);
  const auto file_size = file.tellg();
  if (file_size < std::streamoff(sizeof(CacheHeader))) return false;
  file.seekg(0);
  CacheHeader header{};
  file.read(reinterpret_cast<char*>(&header), sizeof(header));
  if (!file || std::memcmp(header.magic, kMagic.data(), kMagic.size()) ||
      header.schema != 1 || header.source_format != uint32_t(input.format) ||
      header.source_hash != input.content_hash || header.width != input.width ||
      header.height != input.height || header.mip_count != input.mips.size() ||
      header.mip_count > kMaxMipCount ||
      header.payload_size > kMaxTextureBytes) return false;
  const uint64_t expected_size = sizeof(header) +
      uint64_t(header.mip_count) * sizeof(CacheMip) + header.payload_size;
  if (uint64_t(file_size) != expected_size) return false;
  std::array<CacheMip, kMaxMipCount> disk_mips;
  file.read(reinterpret_cast<char*>(disk_mips.data()),
            std::streamsize(header.mip_count * sizeof(CacheMip)));
  if (!file) return false;
  Prepared candidate;
  candidate.format = OutputFormat::kAstc4x4;
  candidate.mips.reserve(header.mip_count);
  for (size_t i = 0; i < header.mip_count; ++i) {
    const CacheMip& disk = disk_mips[i];
    const Mip& source = input.mips[i];
    if (disk.level != source.level || disk.width != source.width ||
        disk.height != source.height || disk.base_array_layer != source.base_array_layer ||
        disk.size != EncodedMipBytes(source) || disk.offset > header.payload_size ||
        disk.size > header.payload_size - disk.offset) return false;
    Mip mip = source;
    mip.buffer_row_length = 0;
    mip.buffer_image_height = 0;
    mip.payload_offset = size_t(disk.offset);
    mip.payload_size = size_t(disk.size);
    candidate.mips.push_back(mip);
  }
  candidate.payload.resize(size_t(header.payload_size));
  file.read(reinterpret_cast<char*>(candidate.payload.data()),
            std::streamsize(candidate.payload.size()));
  if (!file || Checksum(candidate.payload) != header.payload_checksum) return false;
  candidate.cache_hit = true;
  candidate.cache_persisted = true;
  output = std::move(candidate);
  return true;
}

bool WriteCache(const std::filesystem::path& path, const Input& input,
                const Prepared& prepared) {
  std::lock_guard lock(cache_mutex);
  std::error_code ec;
  std::filesystem::create_directories(path.parent_path(), ec);
  if (ec) return false;
  const auto space = std::filesystem::space(path.parent_path(), ec);
  if (ec || space.available < prepared.payload.size() + kMinimumFreeBytes) return false;
  // The experiment keeps a hard per-installation disk bound. If it is reached,
  // conversion still works for the current session but is not persisted.
  auto& usage = CacheAccounting(path.parent_path());
  if (!usage.valid) return false;
  const uint64_t file_bytes = sizeof(CacheHeader) + prepared.mips.size() * sizeof(CacheMip) +
                              prepared.payload.size();
  const uint64_t old_bytes = std::filesystem::exists(path, ec)
                              ? std::filesystem::file_size(path, ec) : 0;
  if (ec || usage.bytes < old_bytes || file_bytes > usage.budget ||
      usage.bytes - old_bytes > usage.budget - file_bytes) return false;
  CacheHeader header{};
  std::memcpy(header.magic, kMagic.data(), kMagic.size());
  header.source_format = uint32_t(input.format);
  header.source_hash = input.content_hash;
  header.width = input.width;
  header.height = input.height;
  header.mip_count = uint32_t(prepared.mips.size());
  header.payload_size = prepared.payload.size();
  header.payload_checksum = Checksum(prepared.payload);
  const auto temp = path.string() + ".tmp-" + std::to_string(
      std::chrono::steady_clock::now().time_since_epoch().count());
  {
    std::ofstream file(temp, std::ios::binary | std::ios::trunc);
    file.write(reinterpret_cast<const char*>(&header), sizeof(header));
    for (const Mip& mip : prepared.mips) {
      const CacheMip disk{mip.level, mip.width, mip.height, mip.base_array_layer,
                          mip.payload_offset, mip.payload_size};
      file.write(reinterpret_cast<const char*>(&disk), sizeof(disk));
    }
    file.write(reinterpret_cast<const char*>(prepared.payload.data()),
               std::streamsize(prepared.payload.size()));
    file.flush();
    if (!file) {
      std::filesystem::remove(temp, ec);
      return false;
    }
  }
  std::filesystem::rename(temp, path, ec);
  if (ec) { std::filesystem::remove(temp, ec); return false; }
  usage.bytes = usage.bytes - old_bytes + file_bytes;
  return true;
}

}  // namespace

std::string TextureCacheKey(const Input& input) { return CacheKey(input); }

void TrimRuntimeUploads() { uploads.Clear(true); }

bool PrimeRuntimeCache(const std::filesystem::path& root, std::string* error) {
  std::lock_guard lock(cache_mutex);
  bool valid = false;
  try {
    valid = CacheAccounting(root / "astc-v1").valid;
  } catch (const std::filesystem::filesystem_error&) {
    cache_usage[(root / "astc-v1").string()].valid = false;
  }
  if (!valid) SetError(error, "Cannot inspect texture cache storage.");
  return valid;
}

bool SetPreparationCacheBudget(const std::filesystem::path& root, uint64_t bytes,
                               std::string* error) {
  if (bytes < kMaxCacheBytes || bytes > kMaximumPreparationBudget) {
    SetError(error, "Prepared textures exceed the 16 GiB cache limit."); return false;
  }
  std::lock_guard lock(cache_mutex);
  std::error_code ec;
  std::filesystem::create_directories(root / "astc-v1", ec);
  if (ec) { SetError(error, "Cannot create texture cache."); return false; }
  const auto temp = root / "cache-budget.txt.tmp";
  { std::ofstream file(temp); file << bytes << '\n'; file.flush();
    if (!file) { SetError(error, "Cannot save texture cache budget."); return false; } }
  std::filesystem::rename(temp, root / "cache-budget.txt", ec);
  if (ec) { SetError(error, "Cannot publish texture cache budget."); return false; }
  cache_usage[(root / "astc-v1").string()].valid = false;
  auto& usage = CacheAccounting(root / "astc-v1"); usage.budget = bytes;
  if (!usage.valid) SetError(error, "Cannot inspect texture cache storage.");
  return usage.valid;
}

bool DeletePreparedCache(const std::filesystem::path& root, std::string* error) {
  std::lock_guard lock(cache_mutex);
  std::error_code ec;
  for (const char* name : {"preparation-state.json", "prepared-cache-index.json"}) {
    std::filesystem::remove(root / name, ec);
    if (ec) { SetError(error, "Cannot reset texture preparation status."); return false; }
  }
  std::filesystem::remove_all(root / "astc-v1", ec);
  cache_usage.erase((root / "astc-v1").string());
  uploads.Clear();
  if (ec) { SetError(error, "Some prepared textures could not be deleted. Try again before Play."); return false; }
  return true;
}

bool DecodeToRgba8(const Input& input, Prepared& output, std::string* error) {
  if (!ValidInput(input, error)) return false;
  Prepared candidate;
  candidate.format = OutputFormat::kRgba8;
  if (!AllocatePayload(input, candidate, error)) return false;
  for (size_t i = 0; i < input.mips.size(); ++i)
    DecodeMip(input, input.mips[i], candidate.payload.data() + candidate.mips[i].payload_offset);
  output = std::move(candidate);
  return true;
}

static bool PrepareAstcImpl(const Input& input, const std::filesystem::path& preparation_root,
                            Prepared& output, std::string* error,
                            std::shared_ptr<const Prepared>* borrowed) {
  if (!ValidInput(input, error)) return false;
  for (const Mip& mip : input.mips) {
    if (mip.depth != 1) {
      SetError(error, "3D BC textures use the RGBA8 fallback in this experiment.");
      return false;
    }
  }
  const auto path = preparation_root / "astc-v1" / (CacheKey(input) + ".bin");
  FileStamp before{};
  const bool stamped = borrowed && Stamp(path, before);
  if (stamped) {
    *borrowed = uploads.Find(path, before, input);
    if (*borrowed) return true;
  }
  if (ReadCache(path, input, output, stamped)) {
    // Only admit fully checked files that stayed unchanged across the read.
    FileStamp after{};
    if (stamped && Stamp(path, after) && before == after)
      *borrowed = uploads.Store(path, before, input, output);
    return true;
  }

  Prepared candidate;
  candidate.format = OutputFormat::kAstc4x4;
  if (!AllocatePayload(input, candidate, error)) return false;
  // The fixed-quality single-thread encoder can process multiple images after
  // reset. Each caller thread owns its context and releases it at thread exit.
  static thread_local EncoderContext encoder{nullptr, astcenc_context_free};
  if (!EnsureEncoder(encoder, error)) return false;
  std::vector<uint8_t> rgba;
  const astcenc_swizzle swizzle{ASTCENC_SWZ_R, ASTCENC_SWZ_G, ASTCENC_SWZ_B, ASTCENC_SWZ_A};
  for (size_t i = 0; i < input.mips.size(); ++i) {
    const auto& source = input.mips[i];
    const auto& mip = candidate.mips[i];
    rgba.resize(DecodedMipBytes(source));
    DecodeMip(input, source, rgba.data());
    void* slice = rgba.data();
    astcenc_image image{source.width, source.height, 1, ASTCENC_TYPE_U8, &slice};
    const auto result = astcenc_compress_image(encoder.get(), &image, &swizzle,
        candidate.payload.data() + mip.payload_offset, mip.payload_size, 0);
    if (result != ASTCENC_SUCCESS || astcenc_compress_reset(encoder.get()) != ASTCENC_SUCCESS) {
      encoder.reset();
      SetError(error, "ASTC compression failed.");
      return false;
    }
  }
  candidate.cache_persisted = WriteCache(path, input, candidate);
  output = std::move(candidate);
  return true;
}

bool PrepareAstc4x4(const Input& input, const std::filesystem::path& preparation_root,
                    Prepared& output, std::string* error) {
  return PrepareAstcImpl(input, preparation_root, output, error, nullptr);
}

bool PrepareForBackend(const Input& input, const BackendPolicy& policy,
                       BackendPayload& output, std::string* error) {
  BackendPayload candidate;
  if (policy.source_bc_supported && !policy.astc_enabled) {
    output = std::move(candidate);
    if (error) error->clear();
    return true;
  }
  const auto started = std::chrono::steady_clock::now();
  std::string preparation_error;
  const bool use_astc = policy.astc_enabled && policy.astc_supported &&
      !policy.preparation_root.empty() &&
      PrepareAstcImpl(input, policy.preparation_root, candidate.converted, &preparation_error,
                      policy.share_cached_astc ? &candidate.borrowed : nullptr);
  if (use_astc) {
    candidate.storage = PayloadStorage::Astc4x4;
    candidate.outcome = candidate.View().cache_hit ? PreparationOutcome::AstcCacheHit
                                                   : PreparationOutcome::AstcEncoded;
  } else {
    if (!policy.rgba8_supported) {
      SetError(error, "No supported BC, ASTC or RGBA8 payload route.");
      return false;
    }
    candidate.fallback_reason = std::move(preparation_error);
    if (!DecodeToRgba8(input, candidate.converted, error)) return false;
    candidate.storage = PayloadStorage::Rgba8;
    candidate.outcome = policy.astc_enabled ? PreparationOutcome::RgbaFallback
                                          : PreparationOutcome::RgbaControl;
  }
  candidate.elapsed_ms = uint64_t(std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::steady_clock::now() - started).count());
  output = std::move(candidate);
  if (error) error->clear();
  return true;
}

const char* OutcomeName(PreparationOutcome outcome) {
  switch (outcome) {
    case PreparationOutcome::BcDirect: return "bc-direct";
    case PreparationOutcome::AstcCacheHit: return "astc-cache-hit";
    case PreparationOutcome::AstcEncoded: return "astc-encoded";
    case PreparationOutcome::RgbaControl: return "rgba8-control";
    case PreparationOutcome::RgbaFallback: return "rgba8-fallback";
  }
  return "unknown";
}

void RecordObservedTexture(const std::filesystem::path& preparation_root,
                           const Input& input, const Prepared* result,
                           const char* outcome, uint64_t elapsed_ms) {
  static std::mutex mutex;
  static std::unordered_set<std::string> seen;
  std::lock_guard lock(mutex);
  const std::string key = CacheKey(input);
  if (seen.size() >= 20000 || !seen.insert(key).second) return;
  std::error_code ec;
  std::filesystem::create_directories(preparation_root, ec);
  if (ec) return;
  const auto path = preparation_root / "observed-textures.jsonl";
  if (std::filesystem::exists(path, ec) &&
      std::filesystem::file_size(path, ec) > 8u * 1024u * 1024u) return;
  std::ofstream file(path, std::ios::app);
  if (!file) return;
  file << "{\"schemaVersion\":1,\"key\":\"" << key
       << "\",\"sourceFormat\":" << uint32_t(input.format)
       << ",\"width\":" << input.width << ",\"height\":" << input.height
       << ",\"mips\":" << input.mips.size()
       << ",\"sourceBytes\":" << input.payload.size()
       << ",\"resultBytes\":" << (result ? result->payload.size() : 0)
       << ",\"cacheHit\":" << (result && result->cache_hit ? "true" : "false")
       << ",\"elapsedMs\":" << elapsed_ms
       << ",\"outcome\":\"" << outcome << "\"}\n";
}

}  // namespace theft4::astc
