#include "theft4_retail_mode.h"
#include "theft4_metal_frame.h"
#include "theft4_metal_host_shaders.h"
#include "theft4_p31_thermal_policy.h"
#include "theft4_p38_depth_view.h"
#include <algorithm>
#include <chrono>
#include <bit>
#include <map>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <nlohmann/json.hpp>

namespace theft4::metal {
namespace {
constexpr uint64_t kSurfaceBudget=1024ull*1024*1024;
MTLTextureType Type(render::ImageKind k) {
  const MTLTextureType types[]{MTLTextureType2D,MTLTextureType2DArray,MTLTextureType3D,MTLTextureTypeCube,MTLTextureTypeCubeArray};
  return types[size_t(k)];
}
size_t PixelBytes(render::Format f) {
  using F=render::Format;
  switch(f) {
    case F::R8Unorm:case F::Stencil8:return 1;
    case F::RG8Unorm:case F::R16Unorm:case F::R16Float:return 2;
    case F::RGBA16Unorm:case F::RGBA16Float:case F::RG32Float:case F::Depth32FloatStencil8:return 8;
    case F::RGBA32Float:return 16;
    default:return 4;
  }
}
uint64_t SurfaceBytes(const render::Surface& s) {
  uint64_t bytes=0;
  for(uint32_t level=0;level<s.levels;++level)
    bytes+=uint64_t(std::max(1u,s.width>>level))*std::max(1u,s.height>>level)*PixelBytes(s.format)*
           render::SurfaceSlices(s)*s.samples;
  return bytes;
}
MTLLoadAction Load(render::Load value){return value==render::Load::Clear ? MTLLoadActionClear :
  value==render::Load::Load ? MTLLoadActionLoad : MTLLoadActionDontCare;}
MTLStoreAction Store(render::Store value) {
  switch(value){case render::Store::Store:return MTLStoreActionStore;
    case render::Store::Resolve:return MTLStoreActionMultisampleResolve;
    case render::Store::StoreAndResolve:return MTLStoreActionStoreAndMultisampleResolve;
    default:return MTLStoreActionDontCare;}
}
}
struct FrameAdapter::Impl {
  const bool diagnostics=!theft4_retail_mode();
  struct Entry {
    std::weak_ptr<const render::Surface> owner;
    render::Surface descriptor;
    id<MTLTexture> texture=nil;
    bool external=false;
    std::map<render::SurfaceView,id<MTLTexture>> views;
    std::map<render::SurfaceView,id<MTLTexture>> sampled_views;
    std::map<render::SampledSurfaceView,id<MTLTexture>> sampled_ranges;
  };
  Renderer& renderer;
  PlanAdapter draws;
  FrameUploadPool uploads;
  const bool reuse_frame_uploads;
  HostShaderStore host;
  std::map<std::tuple<render::HostProgram,render::Pipeline,std::array<uint32_t,8>,bool>,std::shared_ptr<const Pipeline>> host_pipelines;
  std::set<std::pair<render::HostProgram,std::array<uint32_t,8>>> resolve_specializations;
  std::string pipeline_cache_directory;
  bool host_cache_dirty=false;
  size_t maximum_resolve_specializations;
  std::map<render::SurfaceKey,Entry> surfaces;
  render::SurfaceContents contents;
  render::FrameValidationScratch admission;
  const bool p39_native_view_cache_bypass=[] {
    const char* v=std::getenv("THEFT4_P39_NATIVE_VIEW_CACHE_BYPASS");
    return !v||std::strcmp(v,"0")!=0;
  }();
  const bool p38_depth_view_fastpath=[] {
    const char* v=std::getenv("THEFT4_P38_DEPTH_VIEW_FASTPATH");
    return !v||std::strcmp(v,"0")!=0;
  }();
  const bool p29_parallel_validation=[] {
    const auto* v=std::getenv("THEFT4_P29_PARALLEL_VALIDATION");
    return !v||std::strcmp(v,"0")!=0;
  }();
  uint64_t p29_submissions=0;
  render::FrameAttachmentAnalysis attachments;
  FrameResourceStats stats;
  FrameTiming timing;
  std::set<std::string> logged_preparation_errors;
  explicit Impl(Renderer& r,size_t maximum,size_t budget,bool reuse):renderer(r),
      draws(r,reuse?budget-FrameUploadPool::Budget(budget):budget),uploads(r,FrameUploadPool::Budget(budget)),
      reuse_frame_uploads(reuse),host(r),maximum_resolve_specializations(std::min(maximum,size_t(128))){}
  void Forget(render::SurfaceKey key) {
    auto first=contents.lower_bound(render::SurfaceView{key});
    auto last=first;while(last!=contents.end()&&last->surface==key)++last;
    contents.erase(first,last);
  }
  bool Ensure(const std::shared_ptr<const render::Surface>& s,id<MTLTexture> external,std::string& error) {
    if(external && (external.device!=renderer.Device()||external.textureType!=MTLTextureType2D||external.sampleCount!=1||
       external.width!=s->width||external.height!=s->height||external.pixelFormat!=PlanAdapter::PixelFormat(s->format)||
       s->kind!=render::ImageKind::Texture2D||s->levels!=1||s->layers!=1||s->samples!=1)) {
      error="Drawable allocation differs from the declared Metal frame output";return false;
    }
    if(auto it=surfaces.find(s->key);it!=surfaces.end()) {
      // P64: s is already a strong owner. Exact control-block equality
      // proves liveness for a hit without a weak_ptr.lock()/release pair.
      if(!it->second.owner.expired()) {
        if(it->second.owner.owner_before(s)||s.owner_before(it->second.owner)||it->second.descriptor!=*s||
           it->second.external!=bool(external)) {
          error="Mutable Metal surface generation changed identity for allocation "+std::to_string(s->key.id)+" generation "+std::to_string(s->key.generation)+" (owner="+std::to_string(it->second.owner.owner_before(s)||s.owner_before(it->second.owner))+", descriptor="+std::to_string(it->second.descriptor!=*s)+", external="+std::to_string(it->second.external!=bool(external))+")";return false;
        }
        // CAMetalLayer rotates physical drawables for the same logical output.
        // Each encoded command buffer retains its own texture, so rebinding the
        // next submission cannot replace an earlier in-flight attachment.
        if(external)it->second.texture=external;
        return true;
      }
      if(!it->second.external)stats.allocated_bytes-=SurfaceBytes(it->second.descriptor);
      surfaces.erase(it);Forget(s->key);
    }
    if(external) {
      surfaces.emplace(s->key,Entry{s,*s,external,true,{},{}});if(diagnostics)++stats.surface_creates;return true;
    }
    const auto bytes=SurfaceBytes(*s);
    if(bytes>kSurfaceBudget||stats.allocated_bytes>kSurfaceBudget-bytes) {
      error="Mutable Metal frame target budget exceeded";return false;
    }
    if(![renderer.Device() supportsTextureSampleCount:s->samples]) {
      error="Frame target sample count is unsupported on this Metal device";return false;
    }
    auto d=[MTLTextureDescriptor new];d.textureType=s->samples>1 ? MTLTextureType2DMultisample : Type(s->kind);
    d.pixelFormat=PlanAdapter::PixelFormat(s->format);d.width=s->width;d.height=s->height;
    d.mipmapLevelCount=s->levels;d.arrayLength=s->layers;d.sampleCount=s->samples;
    d.storageMode=MTLStorageModePrivate;d.hazardTrackingMode=MTLHazardTrackingModeTracked;
    // PixelFormatView disables Apple's lossless render-target compression.
    // Same-format, linear/sRGB, ranged and swizzled color aliases don't need
    // it. Admission rejects other color reinterpretations. Combined depth /
    // stencil storage still needs the flag for its X32_Stencil8 sampling view.
    d.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    if(s->format==render::Format::Depth32FloatStencil8)d.usage|=MTLTextureUsagePixelFormatView;
    auto texture=renderer.Texture(d,error);if(!texture)return false;
    surfaces.emplace(s->key,Entry{s,*s,texture,false,{},{}});stats.allocated_bytes+=bytes;if(diagnostics)++stats.surface_creates;
    return true;
  }
  id<MTLTexture> View(const render::SurfaceView& view,std::string& error) {
    auto it=surfaces.find(view.surface);
    if(it==surfaces.end()||it->second.owner.expired()) {
      error="Missing mutable Metal surface owner";return nil;
    }
    auto& entry=it->second;
    if(entry.external)return entry.texture;
    // A full, single-subresource color 2D view is the original allocation.
    // Avoid a view object and a map lookup for common render targets. Mip,
    // array, depth/stencil and multisample views keep their existing path.
    if(view.aspect==render::Aspect::Color&&view.level==0&&view.slice==0&&
       entry.descriptor.kind==render::ImageKind::Texture2D&&
       entry.descriptor.levels==1&&entry.descriptor.layers==1&&entry.descriptor.samples==1)
      return entry.texture;
    if(auto found=entry.views.find(view);found!=entry.views.end())return found->second;
    if(entry.descriptor.samples>1)return entry.texture;
    // Select the exact mip and layer for both attachment and sampled aliases.
    // The resulting 2D view exposes the correct dimensions to draw admission.
    auto texture=[entry.texture newTextureViewWithPixelFormat:entry.texture.pixelFormat
      textureType:MTLTextureType2D levels:NSMakeRange(view.level,1) slices:NSMakeRange(view.slice,1)];
    if(!texture){error="Metal rejected the ordered frame subresource view";return nil;}
    entry.views.emplace(view,texture);if(diagnostics)++stats.view_creates;return texture;
  }
  MTLRenderPassDescriptor* Pass(const render::Pass& source,std::string& error) {
    auto result=[MTLRenderPassDescriptor renderPassDescriptor];
    if(source.attachmentless_extent[0]) {
      result.renderTargetWidth=source.attachmentless_extent[0];
      result.renderTargetHeight=source.attachmentless_extent[1];result.defaultRasterSampleCount=1;
    }
    const auto assign=[&](MTLRenderPassAttachmentDescriptor* d,const render::Attachment& a) {
      d.texture=View(a.view,error);if(!d.texture)return false;
      d.loadAction=Load(a.load);d.storeAction=Store(a.store);
      if(a.resolve){d.resolveTexture=View(*a.resolve,error);if(!d.resolveTexture)return false;}
      return true;
    };
    for(size_t i=0;i<4;++i)if(source.colors[i]) {
      const auto& a=*source.colors[i];auto d=result.colorAttachments[i];
      if(!assign(d,a))return nil;
      d.clearColor=MTLClearColorMake(a.clear_color[0],a.clear_color[1],a.clear_color[2],a.clear_color[3]);
    }
    if(source.depth) {
      const auto& a=*source.depth;auto d=result.depthAttachment;if(!assign(d,a))return nil;d.clearDepth=a.clear_depth;
      if(a.resolve) {
        d.depthResolveFilter=a.filter==render::ResolveFilter::Min ? MTLMultisampleDepthResolveFilterMin :
          a.filter==render::ResolveFilter::Max ? MTLMultisampleDepthResolveFilterMax : MTLMultisampleDepthResolveFilterSample0;
      }
    }
    if(source.stencil) {
      auto d=result.stencilAttachment;if(!assign(d,*source.stencil))return nil;
      d.clearStencil=source.stencil->clear_stencil;
      if(source.stencil->resolve)d.stencilResolveFilter=MTLMultisampleStencilResolveFilterSample0;
    }
    return result;
  }
  id<MTLTexture> SampledView(const render::SurfaceView& view,std::string& error) {
    auto texture=View(view,error);if(!texture)return nil;
    if(view.aspect!=render::Aspect::Stencil||texture.pixelFormat!=MTLPixelFormatDepth32Float_Stencil8)return texture;
    auto& entry=surfaces.at(view.surface);
    if(auto it=entry.sampled_views.find(view);it!=entry.sampled_views.end())return it->second;
    auto stencil=[texture newTextureViewWithPixelFormat:MTLPixelFormatX32_Stencil8];
    if(!stencil){error="Metal rejected the sampled stencil alias";return nil;}
    entry.sampled_views.emplace(view,stencil);if(diagnostics)++stats.view_creates;return stencil;
  }
  // P40: callers that already resolved the allocation reuse the validated
  // Entry instead of repeating the ordered surfaces-map lookup.
  id<MTLTexture> SampledView(Entry& entry,const render::SampledSurfaceView& view,std::string& error) {
    if(entry.external) {error="Missing retained sampleable Metal allocation";return nil;}
    auto format=PlanAdapter::PixelFormat(view.format==render::Format::Invalid ? entry.descriptor.format : view.format);
    if(view.aspect==render::Aspect::Stencil&&format==MTLPixelFormatDepth32Float_Stencil8)format=MTLPixelFormatX32_Stencil8;
    const std::array identity{render::Swizzle::Red,render::Swizzle::Green,render::Swizzle::Blue,render::Swizzle::Alpha};
    // Host resolve shaders sample a multisample allocation directly. Preserve
    // its texture type when constructing a ranged or swizzled sampling view.
    const auto texture_type=entry.descriptor.samples>1 ? MTLTextureType2DMultisample : Type(view.kind);
    // No format or channel reinterpretation, and the range spans exactly
    // the single subresource. Sampling the original allocation is equivalent.
    const bool native_color_view=
        view.aspect==render::Aspect::Color&&view.kind==render::ImageKind::Texture2D&&
        entry.descriptor.kind==render::ImageKind::Texture2D&&entry.descriptor.samples==1&&
        entry.descriptor.levels==1&&entry.descriptor.layers==1&&
        view.level==0&&view.levels==1&&view.slice==0&&view.slices==1&&
        view.swizzle==identity&&format==entry.texture.pixelFormat;
    // P38: a plain, single-subresource 2D depth map needs no Metal texture
    // view when its native format and sampling contract are unchanged. This
    // is the common shadow-map path; stencil, arrays, mips, swizzles, MSAA and
    // format reinterpretations deliberately keep the original view creation.
    const bool native_depth_view=P38CanReuseDepthTexture({
        p38_depth_view_fastpath,
        view.aspect==render::Aspect::Depth,
        view.kind==render::ImageKind::Texture2D,
        entry.descriptor.kind==render::ImageKind::Texture2D,
        entry.descriptor.format==render::Format::Depth32Float&&format==MTLPixelFormatDepth32Float,
        view.swizzle==identity,
        format==entry.texture.pixelFormat,
        entry.descriptor.samples,entry.descriptor.levels,entry.descriptor.layers,
        view.level,view.levels,view.slice,view.slices});
    // P39: native full-size 2D color/depth views are returned directly and
    // are never inserted into sampled_ranges. Check them before the ordered
    // map lookup to avoid a redundant tree traversal on common texture fetches.
    // Set the flag to 0 to restore the P38 lookup order for A/B measurements.
    if(p39_native_view_cache_bypass&&(native_color_view||native_depth_view))
      return entry.texture;
    if(auto found=entry.sampled_ranges.find(view);found!=entry.sampled_ranges.end())return found->second;
    if(native_color_view||native_depth_view)return entry.texture;
    id<MTLTexture> texture=nil;
    if(view.swizzle==identity) {
      texture=[entry.texture newTextureViewWithPixelFormat:format textureType:texture_type
        levels:NSMakeRange(view.level,view.levels) slices:NSMakeRange(view.slice,view.slices)];
    }else {
      auto channels=MTLTextureSwizzleChannelsMake(MTLTextureSwizzle(view.swizzle[0]),MTLTextureSwizzle(view.swizzle[1]),
        MTLTextureSwizzle(view.swizzle[2]),MTLTextureSwizzle(view.swizzle[3]));
      texture=[entry.texture newTextureViewWithPixelFormat:format textureType:texture_type
        levels:NSMakeRange(view.level,view.levels) slices:NSMakeRange(view.slice,view.slices) swizzle:channels];
    }
    if(!texture){error="Metal rejected the sampled mip/layer/format alias";return nil;}
    entry.sampled_ranges.emplace(view,texture);if(diagnostics)++stats.view_creates;return texture;
  }
  id<MTLTexture> SampledView(const render::SampledSurfaceView& view,std::string& error) {
    auto it=surfaces.find(view.surface);
    if(it==surfaces.end()||it->second.owner.expired()) {
      error="Missing retained sampleable Metal allocation";return nil;
    }
    return SampledView(it->second,view,error);
  }
  std::shared_ptr<const Pipeline> HostPipeline(render::HostProgram program,const render::Pipeline& fixed,
      std::array<uint32_t,8> specialization,bool specialize,std::string& error) {
    if(size_t(program)>=render::kHostPrograms.size()){error="Unknown cached Metal utility";return {};}
    const auto& info=render::kHostPrograms[size_t(program)];
    const auto variant=std::pair{program,specialization};
    if(specialize&&!resolve_specializations.contains(variant)&&resolve_specializations.size()>=maximum_resolve_specializations) {
      specialize=false;specialization={};if(diagnostics)++stats.host_specialization_fallbacks;
    }
    const auto key=std::tuple{program,fixed,specialization,specialize};
    if(auto it=host_pipelines.find(key);it!=host_pipelines.end())return it->second;
    auto vs=host.Resolve("fullscreen_cw_vs",error),ps=host.Resolve(info.name,error,
        specialize ? std::span<const uint32_t>(specialization) : std::span<const uint32_t>{});
    if(!vs.function||!ps.function)return {};
    auto pipeline=BuildFixedPipeline(renderer,fixed,render::Primitive::Triangle,vs,&ps,error);
    if(!pipeline)return {};
    host_pipelines.emplace(key,pipeline);host_cache_dirty=true;
    if(specialize){resolve_specializations.insert(variant);if(diagnostics)stats.host_specializations=resolve_specializations.size();}
    return pipeline;
  }
  void RestoreHostPipelines() {
    if(pipeline_cache_directory.empty())return;
    try {
      const auto path=std::filesystem::path(pipeline_cache_directory)/"host-recipes.json";
      if(!std::filesystem::exists(path)||std::filesystem::file_size(path)>2*1024*1024)return;
      std::ifstream input(path);const auto cache=nlohmann::json::parse(input);
      if(cache.at("schema")!=1||!cache.at("pipelines").is_array()||cache.at("pipelines").size()>2048)return;
      for(const auto& row:cache.at("pipelines"))try {
        const auto program=row.at("program").get<uint32_t>();
        if(program>=render::kHostPrograms.size())continue;
        render::Pipeline p;render::Primitive primitive;
        if(!ReadPipelineRecipe(row.at("pipeline"),p,primitive,false)||primitive!=render::Primitive::Triangle||
           p.vertex!=render::Shader{}||p.fragment!=render::Shader{}||!p.attributes.empty()||
           p.negative_one_to_one||p.streams!=std::array<render::Stream,render::kStreamCount>{})continue;
        const auto required=(1u<<p.samples)-1u;if((p.sample_mask&required)!=required)continue;
        const auto constants=row.at("constants").get<std::array<uint32_t,8>>();
        const bool specialized=row.at("specialized").get<bool>();
        if(!specialized&&constants!=std::array<uint32_t,8>{})continue;
        std::string ignored;HostPipeline(render::HostProgram(program),p,constants,specialized,ignored);
      }catch(...){} // Reject optional malformed rows independently.
    }catch(...){}
    host_cache_dirty=false;
  }
  void SaveHostPipelines() {
    if(!host_cache_dirty||pipeline_cache_directory.empty())return;
    try {
      auto rows=nlohmann::json::array();
      for(const auto& [key,pipeline]:host_pipelines) {
        if(rows.size()==2048)break;
        const auto& [program,fixed,constants,specialized]=key;
        rows.push_back({{"program",uint32_t(program)},{"pipeline",PipelineRecipe(fixed,render::Primitive::Triangle)},
                       {"constants",constants},{"specialized",specialized}});
      }
      const auto path=std::filesystem::path(pipeline_cache_directory)/"host-recipes.json";
      std::filesystem::create_directories(path.parent_path());const auto temporary=path.string()+".tmp";
      std::ofstream stream(temporary);stream<<nlohmann::json{{"schema",1},{"pipelines",rows}};stream.close();
      if(stream&&std::rename(temporary.c_str(),path.c_str())==0)host_cache_dirty=false;
    }catch(...){} // Persistence never determines whether a valid frame renders.
  }
  bool PrepareHost(const render::HostDraw& source,MTLRenderPassDescriptor* pass,Draw& draw,std::string& error) {
    const auto& info=render::kHostPrograms[size_t(source.program)];
    std::array<uint32_t,8> specialization{};bool specialize=false;
    const auto* metadata=host.Metadata(info.name);
    if(metadata&&metadata->resolve_specialization&&source.constants.source&&source.constants.length>=64&&
       source.constants.offset<=source.constants.source->value.size()&&
       source.constants.source->value.size()-source.constants.offset>=64) {
      std::memcpy(specialization.data(),source.constants.source->value.data()+source.constants.offset+16,32);specialize=true;
    }
    if(metadata&&metadata->present_specialization&&source.constants.source&&source.constants.length>=44&&
       source.constants.offset<=source.constants.source->value.size()&&
       source.constants.source->value.size()-source.constants.offset>=44) {
      // These output flags are immutable for this submitted plan. Remove
      // disabled AA, HDR and sharpening from the actual GPU function.
      std::memcpy(specialization.data(),source.constants.source->value.data()+source.constants.offset+20,8);specialize=true;
    }
    auto pipeline=HostPipeline(source.program,source.pipeline,specialization,specialize,error);
    if(!pipeline)return false;
    draws.AcquireDrawBindings(draw);auto& result=draw;
    result.pipeline=std::move(pipeline);result.vertex_count=3;
    id<MTLTexture> target=pass.depthAttachment.texture;
    if(!target)target=pass.stencilAttachment.texture;
    for(size_t i=0;i<4&&!target;++i)target=pass.colorAttachments[i].texture;
    if(!target){error="Host utility has no ordered render target";return false;}
    result.viewport={0,0,double(target.width),double(target.height),0,1};
    result.scissor={source.scissor[0],source.scissor[1],source.scissor[2],source.scissor[3]};
    result.stencil_reference=source.stencil_front_reference;result.stencil_back_reference=source.stencil_back_reference;
    result.blend_color=source.blend_color;
    std::array<HostInput,16> inputs{};size_t input_count=0;
    for(size_t slot=0;slot<source.fetches.size();++slot)if(info.textures&(1u<<slot)) {
      const auto& input=source.fetches[slot];
      auto texture=input.produced ? SampledView(*input.produced,error) : draws.ImageFor(input.image,error);
      if(!texture)return false;
      auto sampler=draws.SamplerFor(*input.sampler,error);if(!sampler)return false;
      inputs[input_count++]={uint32_t(slot),texture,sampler};
    }
    auto constants=info.constants ? draws.ConstantFor(source.constants,error) : BufferView{};
    if(info.constants&&!constants.buffer)return false;
    if(!host.Bind(info.name,{inputs.data(),input_count},constants,result,error))return false;
    return true;
  }
};
FrameAdapter::FrameAdapter(Renderer& renderer,size_t maximum,size_t budget,bool reuse):impl_(std::make_unique<Impl>(renderer,maximum,budget,reuse)){}
FrameAdapter::~FrameAdapter()=default;
void FrameAdapter::ConfigurePipelineCache(const std::string& directory) {
  impl_->pipeline_cache_directory=directory;
  impl_->draws.ConfigurePipelineCache(directory);
  impl_->renderer.ConfigurePipelineArchive(directory+"/pipelines.metalarc");
}
void FrameAdapter::FlushPipelineCache() {
  impl_->draws.FlushPipelineCache();impl_->SaveHostPipelines();impl_->renderer.FlushPipelineArchive();
}
bool FrameAdapter::Open(const std::string& libraries,std::string& error){
  if(!impl_->draws.Open(libraries,error)||!impl_->host.Open(libraries+"/Host",error))return false;
  impl_->host_pipelines.clear();impl_->resolve_specializations.clear();
  impl_->stats.host_specializations=impl_->stats.host_specialization_fallbacks=0;
  impl_->RestoreHostPipelines();return true;
}
Receipt FrameAdapter::Submit(const std::shared_ptr<const render::FramePlan>& plan,std::string& error,render::SurfaceContents* published,bool profile_gpu) {
  return SubmitFrame(plan,{},nil,error,published,profile_gpu);
}
Receipt FrameAdapter::SubmitAndPresent(const std::shared_ptr<const render::FramePlan>& plan,
                                      render::SurfaceKey target,id<CAMetalDrawable> drawable,std::string& error,render::SurfaceContents* published,bool profile_gpu) {
  if(!drawable||!target.id||!target.generation){error="Missing ordered Metal presentation target";return {};}
  return SubmitFrame(plan,target,drawable,error,published,profile_gpu);
}
Receipt FrameAdapter::SubmitDeferred(const std::shared_ptr<const render::FramePlan>& plan,
    render::SurfaceKey target,const AdmissionGate& gate,std::string& error,
    render::SurfaceContents* published,bool profile_gpu) {
  if(!gate||bool(target.id)!=bool(target.generation)){error="Invalid deferred Metal admission";return {};}
  return SubmitFrame(plan,target,nil,error,published,profile_gpu,&gate);
}
template<bool Diagnostics> Receipt FrameAdapter::SubmitFrameImpl(const std::shared_ptr<const render::FramePlan>& plan,
                                 render::SurfaceKey target,id<CAMetalDrawable> drawable,std::string& error,render::SurfaceContents* published,bool profile_gpu,const AdmissionGate* gate) {
  using Clock=std::chrono::steady_clock;
  const auto clock_now=[] {if constexpr(Diagnostics)return Clock::now();else return Clock::time_point{};};
  const auto probe_now=[&] { if constexpr(Diagnostics) return probe_enabled_?Clock::now():Clock::time_point{}; else return Clock::time_point{}; };
  const auto begin=clock_now();
  PipelineCompilationStats before_compilation{};
  ResourceCacheStats before_resources{};size_t before_pipelines=0,before_bindings_reused=0,before_bindings_fresh=0;
  if constexpr(Diagnostics) {
    before_compilation=impl_->renderer.CompilationStats();
    before_resources=ImmutableStats();before_pipelines=PipelineCount();
    before_bindings_reused=impl_->draws.binding_storage_.Hits();
    before_bindings_fresh=impl_->draws.binding_storage_.Misses();
  }
  if(!plan){error="Missing ordered Metal frame plan";return {};}
  if(drawable||(gate&&target.id)) {
    if(!plan->output||*plan->output!=render::SurfaceView{target,0,0,render::Aspect::Color}) {
      error="Drawable must be the declared ordered frame output";return {};
    }
    const auto* final=plan->commands.empty() ? nullptr : std::get_if<render::Pass>(&plan->commands.back());
    if(!final||!final->colors[0]||
       (final->colors[0]->view.surface!=target&&
        (!final->colors[0]->resolve||final->colors[0]->resolve->surface!=target))) {
      error="Drawable must be stored by the final color-zero pass";return {};
    }
    for(const auto& command:plan->commands) {
      if(const auto* copy=std::get_if<render::ImageCopy>(&command)) {
        if(copy->source.surface==target||copy->destination.surface==target) {
          error="Framebuffer-only drawable cannot participate in image copies";return {};
        }
        continue;
      }
      const auto& pass=std::get<render::Pass>(command);
      for(const auto& a:pass.colors)if(a&&a->view.surface==target&&a->load==render::Load::Load) {
        error="Drawable contents must be defined in their presentation pass";return {};
      }
      for(const auto& command:pass.commands) {
        if(const auto* draw=std::get_if<render::FrameDraw>(&command))
          for(const auto& v:draw->produced)if(v&&v->surface==target) {
            error="Framebuffer-only drawable cannot be sampled";return {};
          }
        if(const auto* host=render::GetHostDraw(command))
          for(const auto& input:host->fetches)if(input.produced&&input.produced->surface==target) {
            error="Framebuffer-only drawable cannot be sampled by a host utility";return {};
          }
      }
    }
  }
  profile_gpu=profile_gpu&&Diagnostics;
  Clock::time_point retire_begin{},retire_end{};
  const auto prepare_resources=[&] {
    retire_begin=probe_now();RetireResources(true);retire_end=probe_now();
    impl_->draws.BeginFrameUploadBatch(impl_->reuse_frame_uploads?impl_->uploads.Acquire():nullptr);
  };
  if(!gate)prepare_resources();
  render::SurfaceContents final;
  theft4::StorageCleanup admission_ranges{[&]{impl_->admission.Clear();}};
  theft4::StorageCleanup upload_views{[&]{impl_->draws.EndUploadBatch();}};
  // P31: only optional parallel admission is gated; all draw validation remains.
  const auto p31_tier=theft4::P31EffectiveThermalTier();
  impl_->admission.parallel_minimum_draws=theft4::P31ThermalPolicy::MinimumDraws(p31_tier);
  const bool p31_parallel=impl_->p29_parallel_validation&&p31_tier<3;
  if(!render::ValidateFrame(*plan,impl_->contents,final,error,&impl_->draws.IndexRanges(),impl_->admission,
                            p31_parallel))return {};
  if constexpr(Diagnostics)if(++impl_->p29_submissions%120==1) {
    const auto& a=impl_->admission;
    std::fprintf(stderr,"gta4-metal-p29: enabled=%d batches=%llu parallel-draws=%llu fallbacks=%llu\n",
      int(impl_->p29_parallel_validation),(unsigned long long)a.parallel_batches,
      (unsigned long long)a.parallel_draws,(unsigned long long)a.parallel_fallbacks);
  }
  const auto& draw_ranges=impl_->admission.draw_ranges;
  const auto& surface_index=impl_->admission.surfaces;
  render::AnalyzeFrameAttachments(*plan,impl_->attachments,&surface_index);
  const auto& dead_stores=impl_->attachments.dead_stores;
  const auto& redundant_loads=impl_->attachments.redundant_loads;
  uint64_t avoided_stores=0,avoided_loads=0,native_copies=0,render_passes=0,image_copies=0,avoided_clear_passes=0;
  size_t draw_range_index=0;
  const auto validated=clock_now();
  // P25: the previous command buffer can execute while the current immutable
  // plan is validated. No GPU resource realization or submission before gate.
  auto gate_begin=validated,gate_end=validated;
  if(gate) {
    gate_begin=clock_now();
    if(!(*gate)(drawable,error))return {};
    gate_end=clock_now();
    if(bool(drawable)!=bool(target.id)){error="Deferred Metal drawable does not match target";return {};}
    // Reap resources only after admission has released prior frame owners.
    prepare_resources();
  }
  for(const auto& surface:plan->surfaces)
    if(!impl_->Ensure(surface,drawable&&surface->key==target ? drawable.texture : nil,error))return {};
  // Admission validates the entire immutable plan before encoding. Metal does
  // not execute this command buffer until the final commit, so realization can
  // stream directly into it without a second, owning copy of every draw. Any
  // preparation/encoding failure destroys the uncommitted frame and publishes
  // no new contents. Encoded GPU resources remain retained by Metal.
  const auto begin_frame_start=probe_now();
  auto frame=impl_->renderer.BeginFrame(error);if(!frame)return {};
  const auto begin_frame_end=probe_now();
  frame.RetainUntilCompletion(impl_->draws.frame_upload_batch_);
  if(profile_gpu) {
    std::vector<size_t> mapping;size_t index=0,profile_index=0;
    for(const auto& command:plan->commands) {
      const auto dead=dead_stores[index++];
      const auto* pass=std::get_if<render::Pass>(&command);if(!pass)continue;
      const auto profile=profile_index++;
      if(render::DeadClearPass(*pass,dead))continue;
      const auto copy=render::IdentityResolveCopy(*plan,*pass,&surface_index);
      if(copy&&(!drawable||copy->destination.surface!=target))continue;
      mapping.push_back(profile);
    }
    frame.ProfilePasses(mapping.size(),mapping);
  }
  const auto prepared_at=clock_now();
  size_t preparation_errors=0;std::string first_preparation_error;
  const auto failed_preparation=[&](uint64_t vertex,uint64_t fragment) {
    ++preparation_errors;if(first_preparation_error.empty())first_preparation_error=error;
    if constexpr(Diagnostics) {
      const auto key=std::to_string(vertex)+":"+std::to_string(fragment)+":"+error;
      if(impl_->logged_preparation_errors.size()<32&&impl_->logged_preparation_errors.insert(key).second)
        std::fprintf(stderr,"gta4-metal-preflight: vs=%016llx ps=%016llx reason=%s submitted=false\n",
            (unsigned long long)vertex,(unsigned long long)fragment,error.c_str());
    }
    error.clear();
  };
  size_t command_index=0;
  for(const auto& command:plan->commands) {
    const auto dead=dead_stores[command_index];const auto dead_load=redundant_loads[command_index++];
    if(const auto* copy=std::get_if<render::ImageCopy>(&command)) {
      auto source=impl_->View(copy->source,error),destination=impl_->View(copy->destination,error);
      if(!source||!destination)return {};
      if constexpr(Diagnostics)++image_copies;
      if(!frame.CopyTexture(source,destination,
          MTLOriginMake(copy->source_origin[0],copy->source_origin[1],0),
          MTLOriginMake(copy->destination_origin[0],copy->destination_origin[1],0),
          MTLSizeMake(copy->extent[0],copy->extent[1],1),error,copy->combined_depth_stencil))return {};
      continue;
    }
    const auto& pass=std::get<render::Pass>(command);
    if(render::DeadClearPass(pass,dead)) {
      if constexpr(Diagnostics){++avoided_clear_passes;avoided_stores+=std::popcount(dead);}
      continue;
    }
    if(const auto copy=render::IdentityResolveCopy(*plan,pass,&surface_index);copy&&(!drawable||copy->destination.surface!=target)) {
      auto source=impl_->View(copy->source,error),destination=impl_->View(copy->destination,error);
      if(!source||!destination)return {};
      if constexpr(Diagnostics){++native_copies;++image_copies;}
      if(!frame.CopyTexture(source,destination,MTLOriginMake(0,0,0),MTLOriginMake(0,0,0),
          MTLSizeMake(copy->extent[0],copy->extent[1],1),error))return {};
      continue;
    }
    auto descriptor=impl_->Pass(pass,error);if(!descriptor)return {};
    for(size_t slot=0;slot<4;++slot)if(dead&(1u<<slot)){descriptor.colorAttachments[slot].storeAction=MTLStoreActionDontCare;if constexpr(Diagnostics)++avoided_stores;}
    if(dead&16u){descriptor.depthAttachment.storeAction=MTLStoreActionDontCare;if constexpr(Diagnostics)++avoided_stores;}
    if(dead&32u){descriptor.stencilAttachment.storeAction=MTLStoreActionDontCare;if constexpr(Diagnostics)++avoided_stores;}
    if(dead_load&1u){descriptor.colorAttachments[0].loadAction=MTLLoadActionDontCare;if constexpr(Diagnostics)++avoided_loads;}
    if(!frame.BeginOwnedPass(descriptor,error))return {};
    if constexpr(Diagnostics)++render_passes;
    for(const auto& command:pass.commands) {
      if(const auto* clear=std::get_if<render::RectClear>(&command)) {
        if(!frame.ClearRectangle(Clear{clear->colors,clear->depth,clear->stencil,
            MTLScissorRect{clear->rectangle[0],clear->rectangle[1],clear->rectangle[2],clear->rectangle[3]},
            clear->color,clear->depth_value,clear->stencil_value},error))return {};
        continue;
      }
      Draw draw;theft4::StorageCleanup draw_cleanup{[&]{impl_->draws.RecycleDrawStorage(draw);}};
      if(const auto* host=render::GetHostDraw(command)) {
        if(!impl_->PrepareHost(*host,descriptor,draw,error)) {failed_preparation(0,uint64_t(host->program));continue;}
      } else {
        const auto& item=std::get<render::FrameDraw>(command);
        if(draw_range_index>=draw_ranges.size()||draw_ranges[draw_range_index].capture!=item.capture.get()) {
          error="Immutable draw order changed after frame admission";return {};
        }
        const auto& admitted=draw_ranges[draw_range_index++];
        if(!impl_->draws.PrepareValidated(*item.capture,admitted.maximum_vertex,admitted.index_has_restart,draw,error,true)) {
          failed_preparation(item.capture->draw.pipeline.vertex.hash,item.capture->draw.pipeline.fragment.hash);continue;
        }
        if(item.produced.HasViews()) {
          std::array<id<MTLTexture>,26> produced{};
          bool valid=true;
          for(size_t slot=0;slot<produced.size();++slot)if(item.produced[slot]) {
            produced[slot]=impl_->SampledView(*item.produced[slot],error);if(!produced[slot]){valid=false;break;}
          }
          if(!valid||!impl_->draws.BindProduced(*item.capture,produced,draw,error)) {
            failed_preparation(item.capture->draw.pipeline.vertex.hash,item.capture->draw.pipeline.fragment.hash);continue;
          }
        }
      }
      if(!frame.Encode(draw,error))return {};
    }
    if(!frame.EndPass(error))return {};
  }
  if(preparation_errors) {
    error=first_preparation_error+" ("+std::to_string(preparation_errors)+" draw preparations failed; frame not submitted)";
    return {};
  }
  if(drawable&&!frame.Present(drawable,error))return {};
  const auto commit_start=probe_now();
  auto receipt=frame.Submit(error);if(!receipt)return {};
  const auto commit_end=probe_now();
  for(const auto& surface:plan->surfaces)impl_->Forget(surface->key);
  impl_->contents.insert(final.begin(),final.end());
  if constexpr(Diagnostics) {
  const auto ended=clock_now();const auto after_resources=ImmutableStats();
  const auto ms=[](auto a,auto b){return std::chrono::duration<double,std::milli>(b-a).count();};
  FrameTiming timing;timing.validation_ms=ms(begin,validated);
  timing.preparation_ms=std::max(0.0,ms(validated,prepared_at)-ms(gate_begin,gate_end));
  timing.encoding_ms=ms(prepared_at,ended);timing.commands=plan->commands.size();timing.encoder=frame.Stats();timing.draws=timing.encoder.draws;
  if(probe_enabled_) {
    timing.retirement_ms=ms(retire_begin,retire_end);timing.begin_frame_ms=ms(begin_frame_start,begin_frame_end);
    timing.commit_ms=ms(commit_start,commit_end);timing.finalize_ms=ms(commit_end,ended);
  }
  timing.render_passes=render_passes;timing.image_copies=image_copies;
  timing.pipelines_created=PipelineCount()-before_pipelines;
  timing.buffers_created=after_resources.buffer_creates-before_resources.buffer_creates;
  timing.textures_created=after_resources.texture_creates-before_resources.texture_creates;
  timing.avoided_attachment_stores=avoided_stores;timing.avoided_attachment_loads=avoided_loads;timing.native_identity_copies=native_copies;timing.avoided_clear_passes=avoided_clear_passes;
  timing.binding_storage_reuses=impl_->draws.binding_storage_.Hits()-before_bindings_reused;
  timing.binding_storage_fresh=impl_->draws.binding_storage_.Misses()-before_bindings_fresh;
  const auto compiled=impl_->renderer.CompilationStats();
  timing.compilation={compiled.library_ms-before_compilation.library_ms,compiled.function_ms-before_compilation.function_ms,
      compiled.archive_ms-before_compilation.archive_ms,compiled.pipeline_ms-before_compilation.pipeline_ms};
  timing.uploaded_bytes=after_resources.uploaded_bytes-before_resources.uploaded_bytes;impl_->timing=timing;
  }
  if(published)*published=std::move(final);
  return receipt;
}
Receipt FrameAdapter::SubmitFrame(const std::shared_ptr<const render::FramePlan>& plan,
    render::SurfaceKey target,id<CAMetalDrawable> drawable,std::string& error,render::SurfaceContents* published,bool profile_gpu,const AdmissionGate* gate) {
  return impl_->diagnostics ? SubmitFrameImpl<true>(plan,target,drawable,error,published,profile_gpu,gate)
                            : SubmitFrameImpl<false>(plan,target,drawable,error,published,profile_gpu,gate);
}
id<MTLTexture> FrameAdapter::Output(const render::FramePlan& plan,std::string& error) {
  if(!plan.output||!impl_->contents.contains(*plan.output)) {
    error="Ordered Metal frame has no stored output";return nil;
  }
  return impl_->View(*plan.output,error);
}
id<MTLTexture> FrameAdapter::SampledTexture(const render::FramePlan& plan,
                                          const render::SampledSurfaceView& view,std::string& error) {
  if(!render::ValidateSampledView(plan,view,error))return nil;
  if(!render::SampledViewDefined(view,impl_->contents)) {
    error="Sampled Metal range contains undefined or discarded content";return nil;
  }
  const auto it=impl_->surfaces.find(view.surface);
  const auto declaration=std::find_if(plan.surfaces.begin(),plan.surfaces.end(),
    [&](const auto& s){return s&&s->key==view.surface;});
  if(it==impl_->surfaces.end()||declaration==plan.surfaces.end()) {
    error="Sampled Metal range has no realized allocation";return nil;
  }
  const auto owner=it->second.owner.lock();
  if(!owner||owner.owner_before(*declaration)||declaration->owner_before(owner)||
     it->second.descriptor!=**declaration) {
    error="Sampled Metal allocation declaration changed identity";return nil;
  }
  // P40: `it` is already the exact allocation validated above. Reuse it
  // rather than searching `surfaces` for the same SurfaceKey a second time.
  auto texture=impl_->SampledView(it->second,view,error);if(texture)error.clear();return texture;
}
size_t FrameAdapter::RetireResources(bool bounded) {
  size_t retired=impl_->draws.RetireResources(bounded);
  for(auto it=impl_->surfaces.begin();it!=impl_->surfaces.end();) {
    if(it->second.owner.expired()) {
      impl_->Forget(it->first);if(!it->second.external)impl_->stats.allocated_bytes-=SurfaceBytes(it->second.descriptor);
      it=impl_->surfaces.erase(it);++retired;if(impl_->diagnostics)++impl_->stats.retired;
    }else ++it;
  }
  return retired;
}
FrameTiming FrameAdapter::LastTiming() const{return impl_->timing;}
FrameResourceStats FrameAdapter::Stats() const{return impl_->stats;}
ResourceCacheStats FrameAdapter::ImmutableStats() const {
  auto stats=impl_->draws.ResourceStats();impl_->uploads.AddStats(stats);return stats;
}
size_t FrameAdapter::PipelineCount() const{return impl_->draws.PipelineCount()+impl_->host_pipelines.size();}
}
