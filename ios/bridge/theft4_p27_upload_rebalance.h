#pragma once
#include <cstddef>

namespace theft4 {
// Caller owns the slot-admission lock. A busy slot must never be a donor.
// Copy the page owner before removing it so allocation failure cannot lose it.
template<class Slots>
bool TransferIdleUploadPage(Slots& slots,std::size_t receiver) {
  if(receiver>=slots.size()||!slots[receiver].busy)return false;
  std::size_t donor=slots.size();
  for(std::size_t i=0;i<slots.size();++i) {
    if(i==receiver||slots[i].busy||slots[i].pages.empty())continue;
    if(donor==slots.size()||slots[i].pages.size()>slots[donor].pages.size())donor=i;
  }
  if(donor==slots.size())return false;
  slots[receiver].pages.push_back(slots[donor].pages.back());
  slots[donor].pages.pop_back();
  return true;
}
}
