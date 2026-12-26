// SPDX-License-Identifier: GPL-3.0-or-later
// One budget for everything a read may allocate and compute. guard.cpp replaces
// operator new for this library, so TagLib needs no limits of its own.
#ifndef NAVIS_GUARD_H
#define NAVIS_GUARD_H
#include <cstddef>
#include <cstdint>

namespace navis {

// Active on this thread while one of these lives. Once over a limit, every
// later allocation throws std::bad_alloc, whoever catches the first one.
struct Guard {
  Guard();
  ~Guard();
  Guard(const Guard &) = delete;
  Guard &operator=(const Guard &) = delete;
};

// A limit was passed since the Guard or the last renew().
bool tripped();
// Before a stream read of size bytes: throws if the read is past a limit.
void checkRead(size_t size);
// A new CPU allowance and a clear trip, for a second phase of the same read.
// The bytes in use stay counted.
void renew();

}  // namespace navis
#endif
