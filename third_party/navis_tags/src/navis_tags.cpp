// SPDX-License-Identifier: GPL-3.0-or-later
#include "navis_tags.h"

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>

#ifdef _WIN32
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

#include "aiffproperties.h"
#include "apeproperties.h"
#include "asfproperties.h"
#include "audioproperties.h"
#include "dsdiffproperties.h"
#include "dsfproperties.h"
#include "fileref.h"
#include "flacproperties.h"
#include "mp4properties.h"
#include "shortenproperties.h"
#include "tfilestream.h"
#include "tpropertymap.h"
#include "trueaudioproperties.h"
#include "wavpackproperties.h"
#include "wavproperties.h"

#include "fingerprint.h"

namespace {

// Largest single block TagLib may load. It bounds what a huge (or lying) tag
// can make it allocate; a real cover is far below it.
constexpr size_t kMaxBlock = 64 * 1024 * 1024;

class Stream : public TagLib::FileStream {
 public:
#ifdef _WIN32
  Stream(const wchar_t *path, const char *name)
      : TagLib::FileStream(path, true), name_(name) {}
#else
  Stream(int fd, const char *name)
      : TagLib::FileStream(fd, true), name_(name) {}
#endif

  // The extension of this name is TagLib's first guess at the format.
  TagLib::FileName name() const override {
#ifdef _WIN32
    return TagLib::FileStream::name();
#else
    return name_.c_str();
#endif
  }

  TagLib::ByteVector readBlock(size_t size) override {
    const auto left = length() - tell();
    if (left <= 0) return TagLib::ByteVector();
    size = std::min(size, static_cast<size_t>(left));
    if (size > kMaxBlock) {
      oversized = true;
      return TagLib::ByteVector();
    }
    return TagLib::FileStream::readBlock(size);
  }

  bool oversized = false;

 private:
  std::string name_;
};

void put(std::string &out, char kind, const std::string &key, const char *value,
         size_t size) {
  const auto u32 = [&out](size_t n) {
    for (int i = 0; i < 4; ++i) out.push_back(static_cast<char>(n >> (8 * i)));
  };
  out.push_back(kind);
  u32(key.size());
  out += key;
  u32(size);
  out.append(value, size);
}

void number(std::string &out, const char *key, int value) {
  if (value <= 0) return;
  const std::string text = std::to_string(value);
  put(out, 'N', key, text.data(), text.size());
}

int bitsPerSample(const TagLib::AudioProperties *audio) {
#define BITS(type)                                       \
  if (const auto *p = dynamic_cast<const type *>(audio)) \
    return p->bitsPerSample();
  BITS(TagLib::FLAC::Properties)
  BITS(TagLib::MP4::Properties)
  BITS(TagLib::RIFF::WAV::Properties)
  BITS(TagLib::RIFF::AIFF::Properties)
  BITS(TagLib::WavPack::Properties)
  BITS(TagLib::APE::Properties)
  BITS(TagLib::TrueAudio::Properties)
  BITS(TagLib::ASF::Properties)
  BITS(TagLib::DSF::Properties)
  BITS(TagLib::DSDIFF::Properties)
  BITS(TagLib::Shorten::Properties)
#undef BITS
  return 0;
}

void cover(std::string &out, const TagLib::File *file, int64_t max) {
  const auto pictures = file->complexProperties("PICTURE");
  if (pictures.isEmpty()) return;
  auto chosen = pictures.front();
  for (const auto &picture : pictures) {
    if (picture.value("pictureType").toString() == "Front Cover") {
      chosen = picture;
      break;
    }
  }
  const auto data = chosen.value("data").toByteVector();
  if (data.isEmpty()) return;
  if (static_cast<int64_t>(data.size()) > max) {
    put(out, 'X', "", "", 0);
    return;
  }
  put(out, 'C', chosen.value("mimeType").toString().to8Bit(true), data.data(),
      data.size());
}

// Returns the error key, or nullptr.
const char *parse(std::string &out, Stream &stream, int64_t max_cover,
                  bool with_fingerprint) {
  if (!stream.isOpen()) return "open";
  const TagLib::FileRef ref(&stream);
  if (stream.oversized) return "oversized";
  if (ref.isNull()) return "unreadable";
  const auto *file = ref.file();

  // TagLib takes any bytes under a known extension for that format.
  const auto properties = file->properties();
  const auto *audio = ref.audioProperties();
  if (properties.isEmpty() && (!audio || audio->sampleRate() <= 0))
    return "unreadable";

  for (const auto &[key, values] : properties) {
    const std::string name = key.to8Bit(true);
    for (const auto &value : values) {
      const std::string text = value.to8Bit(true);
      put(out, 'P', name, text.data(), text.size());
    }
  }
  if (audio) {
    number(out, "durationMs", audio->lengthInMilliseconds());
    number(out, "sampleRate", audio->sampleRate());
    number(out, "bitDepth", bitsPerSample(audio));
    number(out, "channels", audio->channels());
    number(out, "bitrate", audio->bitrate());
  }
  if (max_cover > 0) cover(out, file, max_cover);
  if (stream.oversized) return "oversized";

  if (with_fingerprint) {
    std::string format, sample;
    if (navis::fingerprintInput(stream, format, sample))
      put(out, 'F', format, sample.data(), sample.size());
  }
  return nullptr;
}

uint8_t *finish(const std::string &out, size_t *length) {
  auto *buffer = static_cast<uint8_t *>(std::malloc(out.size() + 1));
  if (!buffer) return nullptr;
  std::memcpy(buffer, out.data(), out.size());
  *length = out.size();
  return buffer;
}

// Called from catch blocks, so it must not throw itself.
uint8_t *failure(const char *error, size_t *length) noexcept {
  try {
    std::string out;
    put(out, 'E', error, "", 0);
    return finish(out, length);
  } catch (...) {
    return nullptr;
  }
}

uint8_t *read(Stream &stream, int64_t max_cover, int fingerprint,
              size_t *length) {
  std::string out;
  const char *error = parse(out, stream, max_cover, fingerprint != 0);
  return error ? failure(error, length) : finish(out, length);
}

#ifndef _WIN32
// Takes ownership of owned.
uint8_t *readOwned(int owned, const char *name, int64_t max_cover,
                   int fingerprint, size_t *length) {
  struct stat info {};
  if (fstat(owned, &info) != 0 || !S_ISREG(info.st_mode) ||
      lseek(owned, 0, SEEK_SET) != 0) {
    close(owned);
    return failure("type", length);
  }
  std::unique_ptr<Stream> stream;
  try {
    stream = std::make_unique<Stream>(owned, name);
  } catch (...) {
    close(owned);
    throw;
  }
  // The stream closes the descriptor, but only if it could take it.
  if (!stream->isOpen()) {
    close(owned);
    return failure("open", length);
  }
  return read(*stream, max_cover, fingerprint, length);
}
#endif

}  // namespace

extern "C" {

uint8_t *navis_tags_read_path(const char *path, int64_t max_cover,
                              int fingerprint, size_t *length) {
  try {
    *length = 0;
#ifdef _WIN32
    const int size = MultiByteToWideChar(CP_UTF8, 0, path, -1, nullptr, 0);
    if (size <= 0) return failure("open", length);
    std::wstring wide(static_cast<size_t>(size), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, path, -1, &wide[0], size);
    const DWORD attributes = GetFileAttributesW(wide.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES) return failure("open", length);
    if (attributes & FILE_ATTRIBUTE_DIRECTORY) return failure("type", length);
    Stream stream(wide.c_str(), path);
    return read(stream, max_cover, fingerprint, length);
#else
    // O_NONBLOCK: opening a FIFO must not hang before it is refused.
    const int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return failure("open", length);
    return readOwned(fd, path, max_cover, fingerprint, length);
#endif
  } catch (...) {
    return failure("internal", length);
  }
}

uint8_t *navis_tags_read_fd(int fd, const char *name, int64_t max_cover,
                            int fingerprint, size_t *length) {
  try {
    *length = 0;
#ifdef _WIN32
    (void)fd, (void)name, (void)max_cover, (void)fingerprint;
    return failure("type", length);
#else
    const int owned = dup(fd);
    if (owned < 0) return failure("open", length);
    return readOwned(owned, name, max_cover, fingerprint, length);
#endif
  } catch (...) {
    return failure("internal", length);
  }
}

void navis_tags_free(uint8_t *buffer) { std::free(buffer); }

}  // extern "C"
