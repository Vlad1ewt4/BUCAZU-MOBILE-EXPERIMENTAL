#include "theft4_frame_plan.h"

#include <cassert>
#include <cstdio>

namespace r = theft4::render;

static std::shared_ptr<const r::Surface> Surface(uint64_t id, uint64_t generation) {
  return std::make_shared<const r::Surface>(
      r::Surface{{id,generation},r::Format::RGBA8Unorm,r::ImageKind::Texture2D,32,32});
}

static r::Pass ClearColor(r::SurfaceKey key) {
  r::Pass result;
  result.colors[0] = r::Attachment{.view={key,0,0,r::Aspect::Color},
      .load=r::Load::Clear,.store=r::Store::Store};
  return result;
}

int main() {
  // A frame may retain multiple generations of a logical surface. The plan
  // arrives in acquisition order, which need not match sorted key order.
  const auto newer = Surface(17,2);
  const auto older = Surface(17,1);
  const auto middle = Surface(4,1);
  const r::SurfaceView result{newer->key,0,0,r::Aspect::Color};
  const r::ImageCopy copy{{middle->key,0,0,r::Aspect::Color},result,{},{},{32,32}};
  r::FramePlan frame{.sequence=1,.surfaces={newer,older,middle},
      .commands={ClearColor(newer->key),ClearColor(middle->key),copy},.output=result};
  r::FrameValidationScratch scratch;
  r::SurfaceContents contents;
  std::string error;
  assert(r::ValidateFrame(frame,{},contents,error,nullptr,scratch));
  assert(contents.contains(result));
  assert(scratch.surfaces.Find(older->key)==older.get());
  assert(scratch.surfaces.Find(newer->key)==newer.get());
  assert(scratch.surfaces.Find({17,3})==nullptr);
  r::FrameAttachmentAnalysis indexed;
  r::AnalyzeFrameAttachments(frame,indexed,&scratch.surfaces);
  assert(indexed.dead_stores==r::DeadAttachmentStores(frame));
  assert(indexed.redundant_loads==r::RedundantAttachmentLoads(frame));
  assert(indexed.dead_stores[0]==1);

  frame.surfaces.push_back(Surface(17,2));
  const auto valid_contents = contents;
  assert(!r::ValidateFrame(frame,{},contents,error,nullptr,scratch));
  assert(error=="Invalid or duplicate frame surface generation");
  assert(contents==valid_contents && scratch.surfaces.Find(newer->key)==nullptr);
  frame.surfaces.pop_back();

  // Reuse the same scratch for a later frame that released both generations.
  frame = {.sequence=2,.surfaces={middle},.commands={ClearColor(middle->key)}};
  assert(r::ValidateFrame(frame,{},contents,error,nullptr,scratch));
  assert(scratch.surfaces.Find(older->key)==nullptr);
  assert(scratch.surfaces.Find(middle->key)==middle.get());
  const r::SurfaceView old_view{older->key,0,0,r::Aspect::Color};
  const r::SurfaceView removed{middle->key,1,0,r::Aspect::Color};
  const r::SurfaceView added{middle->key,2,0,r::Aspect::Color};
  const r::SurfaceView retained{middle->key,0,0,r::Aspect::Color};
  r::SurfaceContents previous{old_view,removed,retained};
  const auto* anchor=&*previous.find(retained);
  r::ReplaceDeclaredSurfaceContents(previous,{retained,added},frame.surfaces);
  assert((previous==r::SurfaceContents{old_view,retained,added}));
  assert(&*previous.find(retained)==anchor);
  r::EraseSurfaceContents(previous,middle->key);
  assert(previous==r::SurfaceContents{old_view});
  std::puts("Frame surface index preserves generation identity, attachment analysis and failure atomicity");
}
