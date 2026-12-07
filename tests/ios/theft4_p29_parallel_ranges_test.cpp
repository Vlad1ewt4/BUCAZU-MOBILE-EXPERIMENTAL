#include "../../ios/bridge/theft4_p29_parallel_ranges.h"
#include <cassert>
#include <thread>
#include <vector>
int main(){
  for(std::size_t n=0;n<=20000;++n){
    auto a=theft4::P29Split(n,0),b=theft4::P29Split(n,1);
    assert(a.first==0&&a.second==b.first&&b.second==n);
    assert(a.second-a.first>=b.second-b.first&&a.second-a.first-(b.second-b.first)<=1);
  }
  for(std::size_t n:{512u,513u,2000u,19999u,20000u}){
    std::vector<unsigned> values(n,0);
    auto run=[&](std::size_t lane){auto r=theft4::P29Split(n,lane);for(auto i=r.first;i<r.second;++i)values[i]=unsigned(i+1);};
    std::thread helper(run,1);run(0);helper.join();
    for(std::size_t i=0;i<n;++i)assert(values[i]==i+1);
  }
}
