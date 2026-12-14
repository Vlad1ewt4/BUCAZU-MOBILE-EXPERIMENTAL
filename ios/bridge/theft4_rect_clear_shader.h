#pragma once

#include <cstdint>
#include <string>

namespace theft4::metal {

inline constexpr uint32_t kRectClearColorSlots = 4;
inline constexpr uint32_t kRectClearDepthBit = 1u << kRectClearColorSlots;
inline constexpr uint32_t kRectClearSignatureCount = kRectClearDepthBit * 2;
inline constexpr char kRectClearLibraryName[] = "rectangular_clear";
inline constexpr char kRectClearVertexName[] = "clear_vs";
inline constexpr char kRectClearVertexSource[] =
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "struct ClearVertex { float4 p [[position]]; };\n"
    "vertex ClearVertex clear_vs(uint id [[vertex_id]]) { "
    "const float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)}; "
    "return ClearVertex{float4(p[id],0,1)}; }\n";

inline std::string RectClearFragmentName(uint32_t signature) {
  return "clear_fs_" + std::to_string(signature);
}

inline void AppendRectClearFragment(std::string& source, uint32_t signature) {
  const auto entry = RectClearFragmentName(signature);
  if (signature == 0) {
    source += "fragment void " + entry + "() {}\n";
    return;
  }

  const auto output = "ClearOutput" + std::to_string(signature);
  const bool depth = (signature & kRectClearDepthBit) != 0;
  source += "struct " + output + " { ";
  for (uint32_t slot = 0; slot < kRectClearColorSlots; ++slot) {
    if (!(signature & (1u << slot))) continue;
    const auto index = std::to_string(slot);
    source += "float4 c" + index + " [[color(" + index + ")]]; ";
  }
  if (depth) source += "float d [[depth(any)]]; ";
  source += "};\nfragment " + output + " " + entry +
      "(constant float4* data [[buffer(0)]]) { " + output + " o; ";
  for (uint32_t slot = 0; slot < kRectClearColorSlots; ++slot) {
    if (signature & (1u << slot)) source += "o.c" + std::to_string(slot) + "=data[0]; ";
  }
  if (depth) source += "o.d=data[1].x; ";
  source += "return o; }\n";
}

inline std::string RectClearShaderSource(uint32_t signature) {
  std::string source = kRectClearVertexSource;
  AppendRectClearFragment(source, signature);
  return source;
}

inline std::string RectClearLibrarySource() {
  std::string source = kRectClearVertexSource;
  for (uint32_t signature = 0; signature < kRectClearSignatureCount; ++signature)
    AppendRectClearFragment(source, signature);
  return source;
}

}
