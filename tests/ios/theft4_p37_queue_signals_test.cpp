#include "native_p37_queue_signals.h"
#include <cassert>
#include <chrono>
#include <deque>
#include <mutex>
#include <thread>
#include <cstdio>
using namespace rex::graphics::gta4_native;
using namespace std::chrono_literals;

static void Transfer(bool split) {
  NativeP37QueueSignals signals(split);
  std::mutex mutex;
  std::deque<unsigned> queue;
  constexpr unsigned total=100000, capacity=17;
  bool running=true, active=true, paused=false, started=false;
  unsigned consumed=0;
  std::thread worker([&]{
    std::unique_lock lock(mutex);
    started=true;signals.NotifyAll();
    for (;;) {
      signals.Worker().wait(lock,[&]{return !running||!active||!queue.empty();});
      if(!running&&queue.empty())break;
      if(running&&!active) {
        paused=true;signals.NotifyAll();
        signals.Lifecycle().wait(lock,[&]{return active||!running;});
        paused=false;continue;
      }
      const unsigned item=queue.front();queue.pop_front();
      lock.unlock();signals.NotifyProducer();
      assert(item==consumed++);
      if(item%29==0)std::this_thread::yield();
      lock.lock();
    }
  });
  {std::unique_lock lock(mutex);assert(signals.Lifecycle().wait_for(lock,5s,[&]{return started;}));}
  for(unsigned i=0;i<total;++i){
    std::unique_lock lock(mutex);
    assert(signals.Producer().wait_for(lock,5s,[&]{return queue.size()<capacity;}));
    const bool empty=queue.empty();queue.push_back(i);
    lock.unlock();if(empty)signals.NotifyWorker();
    if(i%1000==0){
      lock.lock();active=false;signals.NotifyAll();
      assert(signals.Lifecycle().wait_for(lock,5s,[&]{return paused;}));
      active=true;signals.NotifyAll();lock.unlock();
    }
  }
  {std::lock_guard lock(mutex);running=false;active=true;}signals.NotifyAll();worker.join();
  assert(consumed==total);
}
static void StopWaiters(bool split) {
  NativeP37QueueSignals signals(split);std::mutex mutex;bool running=true;unsigned ready=0,exited=0;
  auto wait=[&](std::condition_variable& cv){std::unique_lock lock(mutex);++ready;signals.NotifyAll();
    assert(cv.wait_for(lock,5s,[&]{return !running;}));++exited;};
  std::thread p([&]{wait(signals.Producer());}), w([&]{wait(signals.Worker());}), l([&]{wait(signals.Lifecycle());});
  {std::unique_lock lock(mutex);assert(signals.Lifecycle().wait_for(lock,5s,[&]{return ready==3;}));running=false;}
  signals.NotifyAll();p.join();w.join();l.join();assert(exited==3);
}
int main(){for(bool split:{false,true}){Transfer(split);for(int i=0;i<100;++i)StopWaiters(split);}
  std::puts("P37 PASS: 200000 ordered commands, 200 pause/resume cycles, 200 three-waiter shutdown trials");}
