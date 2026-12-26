// SPDX-License-Identifier: GPL-3.0-or-later
//
// Every offset below comes from an untrusted file: all reads go through take(),
// which returns less than asked only past the end, and every size is checked
// before use.
#include "fingerprint.h"

#include <algorithm>
#include <cstdint>
#include <utility>
#include <vector>

namespace navis {
namespace {

using TagLib::ByteVector;
using TagLib::IOStream;

constexpr int64_t kWindow = 32 * 1024;
// Bounds the time and memory a file of tiny pages can cost (16 MiB).
constexpr int kMaxOggPages = 1 << 20;

// The file gave less than its length promised: it shrank, or a read failed.
struct ShortRead {};

ByteVector take(IOStream &stream, int64_t offset, int64_t size) {
  const int64_t length = stream.length();
  if (offset < 0 || size <= 0 || offset >= length) return ByteVector();
  size = std::min(size, length - offset);
  stream.seek(static_cast<TagLib::offset_t>(offset), IOStream::Beginning);
  const ByteVector data = stream.readBlock(static_cast<size_t>(size));
  if (static_cast<int64_t>(data.size()) != size) throw ShortRead();
  return data;
}

uint64_t le(const ByteVector &data, unsigned int at, int bytes) {
  uint64_t value = 0;
  for (int i = bytes - 1; i >= 0; --i)
    value = value << 8 | static_cast<uint8_t>(data[at + i]);
  return value;
}

uint64_t be(const ByteVector &data, unsigned int at, int bytes) {
  uint64_t value = 0;
  for (int i = 0; i < bytes; ++i)
    value = value << 8 | static_cast<uint8_t>(data[at + i]);
  return value;
}

bool is(const ByteVector &data, unsigned int at, const char *text) {
  const ByteVector wanted(text);
  return data.size() >= at + wanted.size() &&
         data.mid(at, wanted.size()) == wanted;
}

void append(std::string &out, const ByteVector &data) {
  out.append(data.data(), data.size());
}

int64_t syncsafe(const ByteVector &data, unsigned int at) {
  int64_t value = 0;
  for (int i = 0; i < 4; ++i) value = value << 7 | (data[at + i] & 0x7f);
  return value;
}

// The length of the audio and up to three windows of it, which read(at, size)
// appends. The start alone would not do, many songs open with the same silence.
template <class Read>
void windows(int64_t size, std::string &out, Read read) {
  for (int i = 0; i < 8; ++i) out.push_back(static_cast<char>(size >> (8 * i)));
  if (size <= 3 * kWindow) {
    read(0, size);
  } else {
    read(0, kWindow);
    read(size / 2 - kWindow / 2, kWindow);
    read(size - kWindow, kWindow);
  }
}

// The audio is one byte range of the file.
bool range(IOStream &stream, int64_t start, int64_t end, std::string &out) {
  if (start < 0 || end <= start || end > stream.length()) return false;
  windows(end - start, out, [&](int64_t at, int64_t size) {
    append(out, take(stream, start + at, size));
  });
  return true;
}

// End of the audio before any ID3v1, APE, Lyrics3 or appended ID3v2 tag.
int64_t beforeTrailingTags(IOStream &stream) {
  int64_t end = stream.length();
  for (int i = 0; i < 8; ++i) {
    int64_t tag = 0;
    const ByteVector v1 = take(stream, end - 128, 3);
    const ByteVector tail = take(stream, end - 32, 32);
    const ByteVector lyrics = take(stream, end - 15, 15);
    const ByteVector footer = take(stream, end - 10, 10);
    if (end >= 128 && is(v1, 0, "TAG")) {
      tag = 128;
    } else if (tail.size() == 32 && is(tail, 0, "APETAGEX")) {
      tag = le(tail, 12, 4) + (le(tail, 20, 4) & 0x80000000u ? 32 : 0);
    } else if (lyrics.size() == 15 && is(lyrics, 6, "LYRICS200")) {
      for (int d = 0; d < 6; ++d) tag = tag * 10 + (lyrics[d] - '0');
      tag += 15;
    } else if (footer.size() == 10 && is(footer, 0, "3DI")) {
      tag = syncsafe(footer, 6) + 20;
    }
    if (tag <= 0 || tag > end) break;
    end -= tag;
  }
  return end;
}

bool flac(IOStream &stream, int64_t at, std::string &out) {
  int64_t offset = at + 4;
  for (int i = 0; i < 1024; ++i) {
    const ByteVector head = take(stream, offset, 4);
    if (head.size() < 4) return false;
    const int type = head[0] & 0x7f;
    const int64_t size = be(head, 1, 3);
    if (type == 0) {
      // Sample rate, channels, depth, sample count and the MD5 of the audio.
      const ByteVector info = take(stream, offset + 4, 34);
      if (info.size() < 34) return false;
      const ByteVector md5 = info.mid(18, 16);
      if (std::any_of(md5.begin(), md5.end(), [](char c) { return c != 0; })) {
        append(out, info.mid(10, 24));
        return true;
      }
    }
    offset += 4 + size;
    if (head[0] & 0x80) return range(stream, offset, beforeTrailingTags(stream), out);
  }
  return false;
}

bool mp4(IOStream &stream, std::string &out) {
  int64_t offset = 0, start = 0, end = 0;
  int found = 0;
  for (int i = 0; i < 1024 && offset < stream.length(); ++i) {
    const ByteVector head = take(stream, offset, 16);
    if (head.size() < 8) return false;
    int64_t header = 8;
    int64_t size = be(head, 0, 4);
    if (size == 1) {
      if (head.size() < 16) return false;
      header = 16;
      size = static_cast<int64_t>(be(head, 8, 8));
    } else if (size == 0) {
      size = stream.length() - offset;
    }
    if (size < header || size > stream.length() - offset) return false;
    if (is(head, 4, "moof")) return false;  // fragmented
    if (is(head, 4, "mdat")) {
      ++found;
      start = offset + header;
      end = offset + size;
    }
    offset += size;
  }
  // Atoms past the last one looked at could hold a second mdat.
  return offset >= stream.length() && found == 1 &&
         range(stream, start, end, out);
}

// The named chunk of a RIFF (little endian) or AIFF (big endian) file.
bool chunk(IOStream &stream, const char *id, bool big, std::string &out) {
  int64_t offset = 12;
  for (int i = 0; i < 1024; ++i) {
    const ByteVector head = take(stream, offset, 8);
    if (head.size() < 8) return false;
    const int64_t size = big ? be(head, 4, 4) : le(head, 4, 4);
    if (is(head, 0, id)) return range(stream, offset + 8, offset + 8 + size, out);
    offset += 8 + size + (size & 1);
  }
  return false;
}

struct Page {
  int64_t offset = 0;
  int64_t body = 0;  // offset of the page body
  int64_t size = 0;  // length of the body
  uint32_t serial = 0;
  int flags = 0;
  ByteVector lacing;
};

bool page(IOStream &stream, int64_t offset, Page &out) {
  const ByteVector head = take(stream, offset, 27 + 255);
  if (head.size() < 27 || !is(head, 0, "OggS") || head[4] != 0) return false;
  const int segments = static_cast<uint8_t>(head[26]);
  out.lacing = head.mid(27, segments);
  if (static_cast<int>(out.lacing.size()) != segments) return false;
  out.offset = offset;
  out.flags = static_cast<uint8_t>(head[5]);
  out.serial = static_cast<uint32_t>(le(head, 14, 4));
  out.body = offset + 27 + segments;
  out.size = 0;
  for (const char value : out.lacing) out.size += static_cast<uint8_t>(value);
  return out.body + out.size <= stream.length();
}

// Vorbis and Opus. A retag rewrites the header pages and renumbers (so also
// re-checksums) the rest: only page bodies are used, as one run of bytes, so
// that other page breaks give the same result. No sample count: a remux may
// trim the end differently.
bool ogg(IOStream &stream, std::string &out) {
  Page p;
  if (!page(stream, 0, p) || !(p.flags & 2)) return false;
  const ByteVector id = take(stream, p.body, 8);
  int headers = 0;
  if (is(id, 0, "\x01vorbis")) headers = 3;
  if (is(id, 0, "OpusHead")) headers = 2;
  if (headers == 0) return false;
  const uint32_t serial = p.serial;

  // Per audio page: the bytes of sound before it, and where its own start.
  std::vector<std::pair<int64_t, int64_t>> parts;
  int64_t total = 0, offset = 0;
  int packets = 0;
  for (int i = 0; offset < stream.length(); ++i) {
    // Every page to the last byte must parse and belong to the same stream.
    if (i == kMaxOggPages || !page(stream, offset, p) || p.serial != serial)
      return false;
    int64_t skip = 0;
    for (const char value : p.lacing) {
      if (packets >= headers) break;
      skip += static_cast<uint8_t>(value);
      if (static_cast<uint8_t>(value) < 255) ++packets;
    }
    if (packets >= headers && skip < p.size) {
      parts.emplace_back(total, p.body + skip);
      total += p.size - skip;
    }
    offset = p.body + p.size;
  }
  if (offset != stream.length() || total == 0) return false;

  windows(total, out, [&](int64_t at, int64_t size) {
    auto part = std::upper_bound(parts.begin(), parts.end(),
                                 std::make_pair(at, INT64_MAX)) -
                1;
    for (; size > 0 && part != parts.end(); ++part) {
      const int64_t next =
          part + 1 == parts.end() ? total : (part + 1)->first;
      const int64_t count = std::min(size, next - at);
      append(out, take(stream, part->second + at - part->first, count));
      at += count;
      size -= count;
    }
  });
  return true;
}

// Length of the MPEG layer III frame with these header bytes, else 0.
int64_t layer3Length(int second, int third) {
  static constexpr int kRates[2][16] = {
      {0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0},
      {0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0}};
  static constexpr int kSamples[3] = {44100, 48000, 32000};
  const int version = second >> 3 & 3;  // 3: MPEG 1, 2: MPEG 2, 0: MPEG 2.5
  const int bitrate = kRates[version == 3 ? 0 : 1][third >> 4] * 1000;
  if ((second & 0x06) != 0x02 || bitrate == 0) return 0;
  const int rate =
      kSamples[third >> 2 & 3] >> (version == 3 ? 0 : version == 2 ? 1 : 2);
  return (version == 3 ? 144 : 72) * bitrate / rate + (third >> 1 & 1);
}

// MP3 and ADTS AAC: the frames between the leading and the trailing tags.
bool frames(IOStream &stream, int64_t at, std::string &format,
            std::string &out) {
  // Some writers leave zeros after the ID3v2 tag.
  const ByteVector gap = take(stream, at, 2 * kWindow);
  unsigned int zeros = 0;
  while (zeros < gap.size() && gap[zeros] == 0) ++zeros;
  const ByteVector head = take(stream, at + zeros, 3);
  if (head.size() < 3 || static_cast<uint8_t>(head[0]) != 0xff) return false;
  const int second = static_cast<uint8_t>(head[1]);
  const int third = static_cast<uint8_t>(head[2]);
  if ((second & 0xf6) == 0xf0) {
    format = "aac";
  } else if ((second & 0xe0) == 0xe0 && (second & 0x18) != 0x08 &&
             (second & 0x06) != 0 && (third & 0xf0) != 0xf0 &&
             (third & 0x0c) != 0x0c) {
    format = "mpeg";
  } else {
    return false;
  }
  int64_t start = at + zeros;
  // A Xing, Info or VBRI first frame holds no sound and rewriters redo it.
  if (format == "mpeg") {
    const ByteVector first = take(stream, start, 48);
    if (is(first, 36, "VBRI") || first.find("Xing") >= 0 ||
        first.find("Info") >= 0)
      start += layer3Length(second, third);
  }
  return range(stream, start, beforeTrailingTags(stream), out);
}

bool detect(IOStream &stream, std::string &format, std::string &sample) {
  int64_t at = 0;
  for (int i = 0; i < 8; ++i) {
    const ByteVector id3 = take(stream, at, 10);
    if (id3.size() < 10 || !is(id3, 0, "ID3")) break;
    at += 10 + syncsafe(id3, 6) + (id3[5] & 0x10 ? 10 : 0);
  }
  const ByteVector head = take(stream, at, 12);
  if (head.size() < 12) return false;
  if (is(head, 0, "fLaC")) {
    format = "flac";
    return flac(stream, at, sample);
  }
  if (is(head, 0, "wvpk")) {
    format = "wavpack";
    return range(stream, at, beforeTrailingTags(stream), sample);
  }
  if (at == 0 && is(head, 0, "OggS")) {
    format = "ogg";
    return ogg(stream, sample);
  }
  if (at == 0 && is(head, 0, "RIFF") && is(head, 8, "WAVE")) {
    format = "wav";
    return chunk(stream, "data", false, sample);
  }
  if (at == 0 && is(head, 0, "FORM") &&
      (is(head, 8, "AIFF") || is(head, 8, "AIFC"))) {
    format = "aiff";
    return chunk(stream, "SSND", true, sample);
  }
  if (at == 0 && is(head, 4, "ftyp")) {
    format = "mp4";
    return mp4(stream, sample);
  }
  return frames(stream, at, format, sample);
}

}  // namespace

bool fingerprintInput(IOStream &stream, std::string &format,
                      std::string &sample) {
  try {
    return detect(stream, format, sample);
  } catch (const ShortRead &) {
    return false;
  }
}

}  // namespace navis
