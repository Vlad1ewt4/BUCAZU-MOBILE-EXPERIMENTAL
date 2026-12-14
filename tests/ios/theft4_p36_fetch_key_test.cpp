#include "theft4_p36_fetch_key.h"
#include <cassert>
#include <cstdio>
#include <random>
struct Image{int value;}; struct Sampler{int value;};
struct Fetch{std::shared_ptr<const Image> image;std::shared_ptr<const Sampler> sampler;};
using Key=theft4::p36::FetchKey<Image,Sampler,26>;
using Fetches=std::array<Fetch,26>;
template<class T>bool Same(const std::shared_ptr<const T>& a,const std::shared_ptr<const T>& b){return a.get()==b.get()&&!a.owner_before(b)&&!b.owner_before(a);}
int main(){
  std::mt19937 rng(36);Key k;int v=0,f=0,other=0;Fetches a,b;
  std::array<std::shared_ptr<const Image>,8> images{};
  std::array<std::shared_ptr<const Sampler>,8> samplers{};
  for(int i=1;i<8;++i){images[i]=std::make_shared<Image>(Image{i});samplers[i]=std::make_shared<Sampler>(Sampler{i});}
  for(int t=0;t<100000;++t){
    for(auto& x:a)x={images[rng()%8],samplers[rng()%8]};b=a;
    const uint32_t mask=rng()&((1u<<26)-1);
    const auto* vp=(rng()%8)?&v:&other;const auto* fp=(rng()%8)?&f:nullptr;
    k.Remember(&v,&f,mask,a);
    for(unsigned i=0;i<rng()%6;++i){auto& x=b[rng()%26];if(rng()%2)x.image=images[rng()%8];else x.sampler=samplers[rng()%8];}
    bool expected=vp==&v&&fp==&f;
    for(unsigned i=0;i<26;++i)if(mask&(1u<<i))expected=expected&&Same(a[i].image,b[i].image)&&Same(a[i].sampler,b[i].sampler);
    assert(k.Matches(vp,fp,b)==expected);
    if(t%19==0){k.Clear();assert(!k.Matches(&v,&f,a));}
  }
  // Same address but different ownership; aliasing different addresses;
  // expired owner and null alias must all miss. Unused slots may differ.
  a={};b={};Image obj{1};auto x=std::shared_ptr<const Image>(&obj,[](const Image*){});auto y=std::shared_ptr<const Image>(&obj,[](const Image*){});
  a[2].image=x;b[2].image=y;k.Remember(&v,&f,4,a);assert(!k.Matches(&v,&f,b));
  b=a;b[5].image=images[1];assert(k.Matches(&v,&f,b));
  Image second{2};b[2].image=std::shared_ptr<const Image>(x,&second);assert(!k.Matches(&v,&f,b));
  a[2].image=std::shared_ptr<const Image>(x,nullptr);b[2].image.reset();k.Remember(&v,&f,4,a);assert(!k.Matches(&v,&f,b));
  a={};b={};auto z=std::make_shared<Image>(Image{7});std::weak_ptr<Image> weak=z;a[0].image=z;k.Remember(&v,&f,1,a);a={};z.reset();assert(weak.expired());assert(!k.Matches(&v,&f,b));
  k.Remember(&v,&f,1u<<31,b);assert(!k.Matches(&v,&f,b));
  std::puts("P36: 100000 randomized exact-key cases; alias/ownership/clear checks passed");
}
