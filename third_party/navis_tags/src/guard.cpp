// SPDX-License-Identifier: GPL-3.0-or-later
#include "guard.h"

#include <atomic>
#include <cstdlib>
#include <exception>
#include <list>
#include <map>
#include <new>
#include <string>
#include <vector>

#ifdef _WIN32
#include <malloc.h>
#include <windows.h>
#else
#include <time.h>
#ifdef __APPLE__
#include <malloc/malloc.h>
#else
#include <malloc.h>
#endif
#endif

#include "navis_tags.h"

#ifndef NAVIS_MAX_HEAP
#define NAVIS_MAX_HEAP (128 * 1024 * 1024)
#endif
#ifndef NAVIS_MAX_CPU_MS
#define NAVIS_MAX_CPU_MS 10000
#endif

namespace {

// Set only by the tests.
std::atomic<int64_t> max_heap{NAVIS_MAX_HEAP};
std::atomic<int64_t> max_cpu_ms{NAVIS_MAX_CPU_MS};
std::atomic<int64_t> fail_at{0};  // allocation of a read to fail; 0: none
std::atomic<bool> fail_once{false};

// Plain data: nothing here may need a constructor or allocate.
struct State {
  bool active, tripped;
  int64_t used, lowest, allocations, since, bytes, deadline;
};
thread_local State state;

int64_t cpuMillis() {
#ifdef _WIN32
  FILETIME created, exited, kernel, user;
  GetThreadTimes(GetCurrentThread(), &created, &exited, &kernel, &user);
  const auto ticks = [](const FILETIME &t) {
    return (int64_t{t.dwHighDateTime} << 32) | t.dwLowDateTime;
  };
  return (ticks(kernel) + ticks(user)) / 10000;
#else
  timespec now{};
  clock_gettime(CLOCK_THREAD_CPUTIME_ID, &now);
  return int64_t{now.tv_sec} * 1000 + now.tv_nsec / 1000000;
#endif
}

// Looks at the CPU clock (a system call) after 256 events or 1 MB, whichever
// comes first.
void pace(State &s, size_t size) {
  s.bytes += static_cast<int64_t>(size);
  if (++s.since < 256 && s.bytes < 1024 * 1024) return;
  s.since = s.bytes = 0;
  if (cpuMillis() >= s.deadline) s.tripped = true;
}

size_t usable(void *p, size_t align) {
#ifdef _WIN32
  return align ? _aligned_msize(p, align, 0) : _msize(p);
#elif defined(__APPLE__)
  (void)align;
  return malloc_size(p);
#else
  (void)align;
  return malloc_usable_size(p);
#endif
}

// nullptr when refused. align 0: the alignment of malloc.
void *take(size_t size, size_t align) noexcept {
  State &s = state;
  if (s.active) {
    const int64_t n = ++s.allocations;
    const int64_t at = fail_at.load(std::memory_order_relaxed);
    if (at != 0 && n == at) {
      if (fail_once.load(std::memory_order_relaxed) &&
          std::uncaught_exceptions() == 0)
        return nullptr;
      s.tripped = true;
    }
    const int64_t room = max_heap.load(std::memory_order_relaxed) - s.used;
    if (size > static_cast<uint64_t>(room < 0 ? 0 : room)) s.tripped = true;
    pace(s, size);
    // Never refused while an exception unwinds: a second one would terminate.
    if (s.tripped && std::uncaught_exceptions() == 0) return nullptr;
  }
  if (size == 0) size = 1;
  void *p = nullptr;
#ifdef _WIN32
  p = align ? _aligned_malloc(size, align) : std::malloc(size);
#else
  if (align == 0) {
    p = std::malloc(size);
  } else if (posix_memalign(&p, align < sizeof(void *) ? sizeof(void *) : align,
                            size) != 0) {
    p = nullptr;
  }
#endif
  if (p && s.active) s.used += static_cast<int64_t>(usable(p, align));
  return p;
}

void *must(size_t size, size_t align) {
  void *p = take(size, align);
  if (!p) throw std::bad_alloc();
  return p;
}

void give(void *p, size_t align) noexcept {
  if (!p) return;
  State &s = state;
  if (s.active) {
    s.used -= static_cast<int64_t>(usable(p, align));
    if (s.used < s.lowest) s.lowest = s.used;
  }
#ifdef _WIN32
  if (align) return _aligned_free(p);
#endif
  std::free(p);
}

size_t of(std::align_val_t align) { return static_cast<size_t>(align); }

}  // namespace

void *operator new(size_t size) { return must(size, 0); }
void *operator new[](size_t size) { return must(size, 0); }
void *operator new(size_t size, const std::nothrow_t &) noexcept {
  return take(size, 0);
}
void *operator new[](size_t size, const std::nothrow_t &) noexcept {
  return take(size, 0);
}
void *operator new(size_t size, std::align_val_t a) { return must(size, of(a)); }
void *operator new[](size_t size, std::align_val_t a) {
  return must(size, of(a));
}
void *operator new(size_t size, std::align_val_t a,
                   const std::nothrow_t &) noexcept {
  return take(size, of(a));
}
void *operator new[](size_t size, std::align_val_t a,
                     const std::nothrow_t &) noexcept {
  return take(size, of(a));
}
void operator delete(void *p) noexcept { give(p, 0); }
void operator delete[](void *p) noexcept { give(p, 0); }
void operator delete(void *p, size_t) noexcept { give(p, 0); }
void operator delete[](void *p, size_t) noexcept { give(p, 0); }
void operator delete(void *p, const std::nothrow_t &) noexcept { give(p, 0); }
void operator delete[](void *p, const std::nothrow_t &) noexcept { give(p, 0); }
void operator delete(void *p, std::align_val_t a) noexcept { give(p, of(a)); }
void operator delete[](void *p, std::align_val_t a) noexcept { give(p, of(a)); }
void operator delete(void *p, size_t, std::align_val_t a) noexcept {
  give(p, of(a));
}
void operator delete[](void *p, size_t, std::align_val_t a) noexcept {
  give(p, of(a));
}
void operator delete(void *p, std::align_val_t a,
                     const std::nothrow_t &) noexcept {
  give(p, of(a));
}
void operator delete[](void *p, std::align_val_t a,
                       const std::nothrow_t &) noexcept {
  give(p, of(a));
}

#ifdef __APPLE__
// Apple's C++ library cannot be linked statically, and strings grow inside it,
// past our operator new. Compiled here, they grow through it.
template class std::basic_string<char>;
template class std::basic_string<wchar_t>;
#endif

namespace navis {

Guard::Guard() {
  state = State{true, false, 0, 0, 0, 0, 0, 0};
  renew();
}
Guard::~Guard() { state.active = false; }

bool tripped() { return state.tripped; }

void renew() {
  state.tripped = false;
  // Look at the clock at once, so that a limit of 0 trips any read.
  state.since = 255;
  state.deadline = cpuMillis() + max_cpu_ms.load(std::memory_order_relaxed);
}

void checkRead(size_t size) {
  State &s = state;
  pace(s, size);
  if (s.tripped && std::uncaught_exceptions() == 0) throw std::bad_alloc();
}

}  // namespace navis

namespace {

#ifdef _MSC_VER
__declspec(noinline)
#else
__attribute__((noinline))
#endif
int64_t used() {
  return state.used;
}

// Whether growing a T by about bytes is counted, and forgotten when it goes.
template <class T, class Grow>
bool counted(int64_t bytes, Grow grow) {
  const int64_t before = used();
  {
    T value;
    grow(value);
    if (used() - before < bytes || value.size() == 0) return false;
  }
  return used() == before;
}

}  // namespace

extern "C" {

int navis_tags_test_guard(void) {
  const navis::Guard guard;
  int bad = 0;
  if (!counted<std::wstring>(100000 * sizeof(wchar_t), [](std::wstring &s) {
        for (int i = 0; i < 100000; ++i) s.push_back(L'a');
      }))
    bad |= 1;
  if (!counted<std::string>(100000, [](std::string &s) {
        for (int i = 0; i < 100000; ++i) s.append("a");
      }))
    bad |= 2;
  if (!counted<std::vector<int>>(100000 * sizeof(int), [](std::vector<int> &v) {
        for (int i = 0; i < 100000; ++i) v.push_back(i);
      }))
    bad |= 4;
  if (!counted<std::list<int>>(1000 * 2 * sizeof(void *), [](std::list<int> &l) {
        for (int i = 0; i < 1000; ++i) l.push_back(i);
      }))
    bad |= 8;
  if (!counted<std::map<int, int>>(
          1000 * 4 * sizeof(void *), [](std::map<int, int> &m) {
            for (int i = 0; i < 1000; ++i) m[i] = i;
          }))
    bad |= 16;
  return bad;
}

#ifdef NAVIS_TEST_HOOKS
void navis_tags_test_limits(int64_t heap, int64_t cpu_ms, int64_t fail,
                            int once) {
  max_heap = heap < 0 ? NAVIS_MAX_HEAP : heap;
  max_cpu_ms = cpu_ms < 0 ? NAVIS_MAX_CPU_MS : cpu_ms;
  fail_at = fail;
  fail_once = once != 0;
}

void navis_tags_test_last(int64_t *allocations, int64_t *used,
                          int64_t *lowest) {
  *allocations = state.allocations;
  *used = state.used;
  *lowest = state.lowest;
}
#endif

}  // extern "C"
