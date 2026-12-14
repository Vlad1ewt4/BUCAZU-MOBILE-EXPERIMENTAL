#include "theft4_p27_upload_rebalance.h"
#include <array>
#include <cassert>
#include <memory>
#include <random>
#include <set>
#include <vector>
struct Slot {bool busy=false;std::vector<std::shared_ptr<int>> pages;};
int main(){
  std::array<Slot,4> slots{};
  slots[0].busy=true;slots[1].busy=true;
  for(int i=0;i<3;++i)slots[1].pages.push_back(std::make_shared<int>(i));
  for(int i=3;i<5;++i)slots[2].pages.push_back(std::make_shared<int>(i));
  slots[3].pages.push_back(std::make_shared<int>(5));
  auto owner=slots[2].pages.back();
  assert(theft4::TransferIdleUploadPage(slots,0));
  assert(slots[0].pages.back()==owner&&slots[2].pages.size()==1&&slots[1].pages.size()==3);
  assert(theft4::TransferIdleUploadPage(slots,0));
  assert(theft4::TransferIdleUploadPage(slots,0));
  assert(!theft4::TransferIdleUploadPage(slots,0));
  assert(!theft4::TransferIdleUploadPage(slots,2));
  assert(!theft4::TransferIdleUploadPage(slots,4));
  std::mt19937 rng(27);
  for(int round=0;round<100000;++round){
    std::array<Slot,4> s{};std::set<int> original;
    for(auto& slot:s){slot.busy=(rng()%2)!=0;for(unsigned i=rng()%9;i>0;--i){int id=int(original.size());original.insert(id);slot.pages.push_back(std::make_shared<int>(id));}}
    const auto receiver=rng()%4;s[receiver].busy=true;auto prior=s;
    bool expected=false;for(unsigned i=0;i<4;++i)if(i!=receiver&&!s[i].busy&&!s[i].pages.empty())expected=true;
    assert(theft4::TransferIdleUploadPage(s,receiver)==expected);
    std::set<int> after;for(unsigned i=0;i<4;++i){if(i!=receiver&&s[i].busy)assert(s[i].pages==prior[i].pages);for(const auto& p:s[i].pages)assert(after.insert(*p).second);}
    assert(after==original);assert(s[receiver].pages.size()==prior[receiver].pages.size()+unsigned(expected));
  }
}
