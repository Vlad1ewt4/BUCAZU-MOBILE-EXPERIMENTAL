#include "../../ios/bridge/theft4_p31_thermal_policy.h"
#include <cassert>
#include <iostream>
int main(){
  using P=theft4::P31ThermalPolicy;
  using namespace std::chrono;
  P p;unsigned raw=0,reads=0;
  auto sample=[&](int ms){return p.Update(P::Clock::time_point{}+milliseconds(ms),[&]{++reads;return raw;});};
  assert(sample(0)==0&&reads==1);raw=2;
  assert(sample(999)==0&&reads==1);assert(sample(1000)==2&&reads==2);
  raw=3;assert(sample(2000)==3);raw=2;assert(sample(3000)==3);
  assert(sample(12000)==3);assert(sample(13000)==2);
  raw=1;assert(sample(14000)==2);raw=2;assert(sample(15000)==2);
  raw=0;assert(sample(16000)==2);assert(sample(25000)==2);assert(sample(26000)==0);
  assert(P::MinimumDraws(0)==512&&P::MinimumDraws(2)==2048&&P::MinimumDraws(3)>20000);
  assert(P::DetailedCounters(0)&&!P::DetailedCounters(2)&&!P::DetailedCounters(3));
  // Every thermal transition, including fluctuating inputs, can only select
  // one of the three valid admission tiers; polling cannot run more than 1Hz.
  P random;unsigned count=0,last=0;
  for(unsigned i=0;i<100000;++i){
    unsigned t=random.Update(P::Clock::time_point{}+milliseconds(i*10),[&]{++count;return (i*37u^(i>>4))%4;});
    assert(t==0||t==2||t==3);assert(count>=last&&count<=i/100+1);last=count;
  }
  std::cout<<"PASS: thermal escalation, cooldown, polling, thresholds, 100000 samples\n";
}
