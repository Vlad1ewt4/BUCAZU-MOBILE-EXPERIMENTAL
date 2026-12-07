#include "theft4_hot_memo.h"
#include <cassert>
#include <memory>
#include <string>
struct Value {int key=0;std::string payload;};
int main(){
  theft4::HotMemo<Value,2,4> memo;
  auto put=[&](uint64_t hash,int key){return memo.Store(hash,[&](Value& v){v={key,std::to_string(key)};});};
  auto get=[&](uint64_t hash,int key){return memo.Find(hash,[&](const Value& v){return v.key==key;});};
  assert(!get(42,1));auto* first=put(42,1);
  put(42,2);put(42,3);put(42,4);
  assert(get(42,1)==first&&first->payload=="1");
  assert(get(42,2)->payload=="2"&&!get(42,5));
  put(42,5);assert(!get(42,1)&&get(42,5)&&get(42,2));
  put(43,9);assert(get(43,9)&&!get(42,9));
  memo.Clear();assert(!get(42,5)&&!get(43,9));
  struct Owner {const int* address=nullptr;std::weak_ptr<const int> owner;};
  theft4::HotMemo<Owner,1,2> owners;
  int backing=7;auto a=std::shared_ptr<const int>(&backing,[](const int*){});
  auto b=std::shared_ptr<const int>(&backing,[](const int*){});
  owners.Store(0,[&](Owner& e){e={a.get(),a};});
  auto lookup=[&](const std::shared_ptr<const int>& p){return owners.Find(0,[&](const Owner& e){return e.address==p.get()&&!e.owner.owner_before(p)&&!p.owner_before(e.owner);});};
  assert(lookup(a)&&!lookup(b));a.reset();assert(!lookup(b));
  return 0;
}
