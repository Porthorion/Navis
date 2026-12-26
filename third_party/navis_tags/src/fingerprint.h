// SPDX-License-Identifier: GPL-3.0-or-later
#ifndef NAVIS_TAGS_FINGERPRINT_H
#define NAVIS_TAGS_FINGERPRINT_H
#include <string>

#include "tiostream.h"

namespace navis {

// Collects bytes that describe the sound data and not the tags, reading only a
// bounded amount of the file. Returns false for a format or layout where that
// is not known to survive retagging.
bool fingerprintInput(TagLib::IOStream &stream, std::string &format,
                      std::string &sample);

}  // namespace navis
#endif
