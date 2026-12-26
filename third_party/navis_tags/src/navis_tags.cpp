// SPDX-License-Identifier: GPL-3.0-or-later
#include "navis_tags.h"

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <new>
#include <string>
#include <utility>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX  // its min and max macros break std::min
#endif
#include <windows.h>
#else
#include <cerrno>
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
#include "flacfile.h"
#include "flacproperties.h"
#include "id3v1tag.h"
#include "matroskaproperties.h"
#include "mp4properties.h"
#include "oggfile.h"
#include "oggflacfile.h"
#include "speexfile.h"
#include "shortenproperties.h"
#include "tagunion.h"
#include "tiostream.h"
#include "tpropertymap.h"
#include "trueaudioproperties.h"
#include "wavpackproperties.h"
#include "wavproperties.h"

#include "fingerprint.h"
#include "guard.h"

namespace {

// Largest single block TagLib may load. It bounds what a huge (or lying) tag
// can make it allocate; a real cover is far below it.
constexpr size_t kMaxBlock = 64 * 1024 * 1024;

// All reading one file may take while TagLib parses it: a small file can make
// it read the same bytes without end. Memory and CPU time are in guard.cpp.
#ifndef NAVIS_MAX_TOTAL
#define NAVIS_MAX_TOTAL (256 * 1024 * 1024)
#endif

// Longest text value returned, and all of them with their keys.
constexpr size_t kMaxText = 1024 * 1024;
constexpr size_t kMaxAllText = 16 * 1024 * 1024;

// TagLib drops a Xiph comment with more fields than this without saying so.
constexpr uint32_t kMaxComments = 50000;

constexpr size_t kAhead = 16 * 1024;

#ifdef _WIN32
using Handle = HANDLE;
using Name = std::wstring;
#else
using Handle = int;
using Name = std::string;
#endif

// Closes what navis_tags_read_path opened, once, however it is left.
struct Owned {
  Handle handle;
  ~Owned() {
#ifdef _WIN32
    CloseHandle(handle);
#else
    close(handle);
#endif
  }
};

// Read-only, over a handle it does not own, with 64-bit offsets. TagLib's own
// FileStream seeks with `long`, asks the system for the length again and again
// (minutes on a crafted file) and on Windows stops others from writing.
class Stream : public TagLib::IOStream {
 public:
  Stream(Handle file, Name name, int64_t length)
      : file_(file), name_(std::move(name)), length_(length) {}

  // The extension of this name is TagLib's first guess at the format; while
  // byContent is set it is the hint (usually none), and the content decides.
  TagLib::FileName name() const override {
    return byContent ? hint.c_str() : name_.c_str();
  }

  // TagLib takes anything with `fLaC` in its first 1,024 bytes for FLAC, so
  // the containers that may hold one are told apart by their own magic.
  bool hintContainer() {
    const auto head = readBlock(8);
    seek(0, Beginning);
    const char *as = head.startsWith("\x1a\x45\xdf\xa3") ? "x.mka"
                     : head.containsAt("ftyp", 4)          ? "x.m4a"
                                                           : "";
    hint.assign(as, as + std::strlen(as));
    return !hint.empty();
  }

  TagLib::ByteVector readBlock(size_t size) override {
    navis::checkRead(size);
    if (oversized || position_ >= length_) return TagLib::ByteVector();
    size = static_cast<size_t>(std::min<uint64_t>(size, length_ - position_));
    // 64 more for what a tiny read costs beyond its bytes.
    if (size > kMaxBlock || !spend(size + 64)) {
      oversized = true;
      return TagLib::ByteVector();
    }
    TagLib::ByteVector data;
    if (size > kAhead / 4) {
      data = load(position_, size);
    } else {
      // TagLib can ask for four bytes millions of times in a damaged file:
      // small reads come out of one window, not one system call each.
      if (position_ < ahead_at_ || position_ + size > ahead_at_ + ahead_.size()) {
        ahead_at_ = position_;
        ahead_ = load(position_, static_cast<size_t>(std::min<uint64_t>(
                                     kAhead, length_ - position_)));
        if (!spend(ahead_.size())) oversized = true;
      }
      // A copy: mid() would keep the whole window alive with every small read.
      const auto at = static_cast<size_t>(position_ - ahead_at_);
      if (at < ahead_.size())
        data = TagLib::ByteVector(
            ahead_.data() + at,
            static_cast<unsigned int>(std::min<size_t>(size, ahead_.size() - at)));
    }
    position_ += data.size();
    return data;
  }

  void seek(TagLib::offset_t offset, Position from) override {
    const int64_t base = from == Beginning ? 0
                         : from == Current ? position_
                                           : length_;
    if (base + offset >= 0) position_ = base + offset;
  }
  TagLib::offset_t tell() const override {
    return static_cast<TagLib::offset_t>(position_);
  }
  TagLib::offset_t length() override {
    return static_cast<TagLib::offset_t>(length_);
  }
  bool isOpen() const override { return true; }
  bool readOnly() const override { return true; }
  void writeBlock(const TagLib::ByteVector &) override {}
  void insert(const TagLib::ByteVector &, TagLib::offset_t, size_t) override {}
  void removeBlock(TagLib::offset_t, size_t) override {}
  void truncate(TagLib::offset_t) override {}

  // The fingerprint may read the whole file once.
  void allowWholeFile() { budget_ += length_; }

  bool oversized = false;
  bool failed = false;
  bool byContent = true;
  Name hint;

 private:
  bool spend(uint64_t bytes) {
    budget_ -= static_cast<int64_t>(bytes);
    return budget_ >= 0;
  }

  TagLib::ByteVector load(int64_t offset, size_t size) {
    TagLib::ByteVector data(static_cast<unsigned int>(size));
    const size_t done = readAt(data.data(), size, offset);
    // Less than the length promised: it shrank, or the read failed.
    if (done < size) failed = true;
    data.resize(static_cast<unsigned int>(done));
    return data;
  }

  size_t readAt(char *to, size_t size, int64_t offset) const {
    size_t done = 0;
    while (done < size) {
      const int64_t at = offset + static_cast<int64_t>(done);
#ifdef _WIN32
      OVERLAPPED where{};
      where.Offset = static_cast<DWORD>(at);
      where.OffsetHigh = static_cast<DWORD>(at >> 32);
      DWORD count = 0;
      if (!ReadFile(file_, to + done, static_cast<DWORD>(size - done), &count,
                    &where) ||
          count == 0)
        break;
#else
      const ssize_t count = pread(file_, to + done, size - done, at);
      if (count < 0 && errno == EINTR) continue;
      if (count <= 0) break;
#endif
      done += static_cast<size_t>(count);
    }
    return done;
  }

  const Handle file_;
  const Name name_;
  const int64_t length_;
  int64_t position_ = 0;
  TagLib::ByteVector ahead_;
  int64_t ahead_at_ = 0;
  int64_t budget_ = NAVIS_MAX_TOTAL;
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
  // Lossy AAC and WMA report a depth that they do not have.
  if (const auto *p = dynamic_cast<const TagLib::MP4::Properties *>(audio))
    return p->codec() == TagLib::MP4::Properties::ALAC ? p->bitsPerSample() : 0;
  if (const auto *p = dynamic_cast<const TagLib::ASF::Properties *>(audio))
    return p->codec() == TagLib::ASF::Properties::WMA9Lossless
               ? p->bitsPerSample()
               : 0;
  // FLAC in Matroska has its depth; lossy codecs may carry a meaningless one.
  if (const auto *p = dynamic_cast<const TagLib::Matroska::Properties *>(audio))
    return p->codecName() == "A_FLAC" ? p->bitsPerSample() : 0;
  BITS(TagLib::FLAC::Properties)
  BITS(TagLib::RIFF::WAV::Properties)
  BITS(TagLib::RIFF::AIFF::Properties)
  BITS(TagLib::WavPack::Properties)
  BITS(TagLib::APE::Properties)
  BITS(TagLib::TrueAudio::Properties)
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
  const std::string mime = chosen.value("mimeType").toString().to8Bit(true);
  // In one step, with room for the fingerprint behind it: a string that doubles
  // under a large cover can pass the memory limit.
  out.reserve(out.size() + mime.size() + data.size() + 256 * 1024);
  put(out, 'C', mime, data.data(), data.size());
}

// Whether tags already hold what key says, under another name: an old block
// must not add it, or the reader would prefer the stale spelling.
bool hasSibling(const TagLib::PropertyMap &tags, const TagLib::String &key) {
  const auto has = [&tags](const char *name) { return tags.contains(name); };
  const auto lyrics = [](const TagLib::String &name) {
    return name == "LYRICS" || name.startsWith("LYRICS:") ||
           name == "UNSYNCEDLYRICS";
  };
  const auto totalIn = [&tags](const char *name) {
    const auto value = tags.value(name);
    return !value.isEmpty() && value.front().find("/") >= 0;
  };
  if (lyrics(key))
    return std::any_of(tags.begin(), tags.end(), [&lyrics](const auto &tag) {
      return lyrics(tag.first);
    });
  if (key == "ARTIST" || key == "ARTISTS")
    return has("ARTIST") || has("ARTISTS");
  if (key == "ALBUMARTIST" || key == "ALBUMARTISTS" || key == "ALBUM ARTIST")
    return has("ALBUMARTIST") || has("ALBUMARTISTS") || has("ALBUM ARTIST");
  if (key == "TRACKTOTAL" || key == "TOTALTRACKS")
    return has("TRACKTOTAL") || has("TOTALTRACKS") || totalIn("TRACKNUMBER");
  if (key == "DISCTOTAL" || key == "TOTALDISCS")
    return has("DISCTOTAL") || has("TOTALDISCS") || totalIn("DISCNUMBER");
  return false;
}

// The first tag block wins each key; later ones (APE or ID3v1 behind ID3v2,
// RIFF INFO) only fill keys it lacks.
TagLib::PropertyMap properties(const TagLib::File *file) {
  auto all = file->properties();
  if (const auto *blocks = dynamic_cast<const TagLib::TagUnion *>(file->tag())) {
    for (int i = 0; i < 3; ++i) {
      const auto *block = blocks->tag(i);
      if (!block) continue;
      // Genre 0 is Blues, but also what a zero-filled ID3v1 holds.
      const auto *v1 = dynamic_cast<const TagLib::ID3v1::Tag *>(block);
      const bool no_genre = v1 && v1->genreNumber() == 0;
      // Compared with the blocks before this one only, so that both spellings
      // of one block arrive.
      const auto before = all;
      for (const auto &[key, values] : block->properties())
        if (!before.contains(key) && !hasSibling(before, key) &&
            !(no_genre && key == "GENRE"))
          all.insert(key, values);
    }
  }
  // ffmpeg's Matroska and WebM title is the segment's, not a TITLE tag.
  if (!all.contains("TITLE") && file->tag() && !file->tag()->title().isEmpty())
    all.insert("TITLE", file->tag()->title());
  return all;
}

// Whether the Vorbis comment of a FLAC or Ogg file has more fields than TagLib
// reads.
bool tooManyComments(TagLib::File *file, Stream &stream) {
  TagLib::ByteVector block;
  uint64_t at = 0;  // of the vendor string length
  if (auto *ogg = dynamic_cast<TagLib::Ogg::File *>(file)) {
    block = ogg->packet(1);
    if (dynamic_cast<TagLib::Ogg::Speex::File *>(file)) {
      at = 0;
    } else if (dynamic_cast<TagLib::Ogg::FLAC::File *>(file)) {
      if (block.isEmpty() || (block[0] & 0x7f) != 4) return false;
      at = 4;
    } else if (block.startsWith("\x03vorbis")) {
      at = 7;
    } else if (block.startsWith("OpusTags")) {
      at = 8;
    } else {
      return false;
    }
  } else if (dynamic_cast<TagLib::FLAC::File *>(file)) {
    auto offset = file->find("fLaC") + 4;
    for (int i = 0; i < 1024; ++i) {
      stream.seek(offset, Stream::Beginning);
      const auto head = stream.readBlock(4);
      if (head.size() < 4) break;
      const unsigned int size = head.toUInt(1, 3, true);
      if ((head[0] & 0x7f) == 4) {
        block = stream.readBlock(size);
        break;
      }
      if (head[0] & 0x80) break;
      offset += 4 + static_cast<TagLib::offset_t>(size);
    }
  }
  if (block.size() < at + 4) return false;
  at += 4 + uint64_t{block.toUInt(static_cast<unsigned int>(at), false)};
  return block.size() >= at + 4 &&
         block.toUInt(static_cast<unsigned int>(at), false) > kMaxComments;
}

// Returns the error key, or nullptr.
const char *parse(std::string &out, Stream &stream, int64_t max_cover,
                  bool with_fingerprint) {
  // By content first: files with another format's extension are common. What
  // the content does not give away (MP3 with junk before the first frame) is
  // taken by name.
  const bool hinted = stream.hintContainer();
  TagLib::FileRef ref(&stream);
  // A container is what its magic says, whatever its audio properties: by
  // content alone it could turn into the FLAC inside.
  if (!stream.oversized &&
      (ref.isNull() || (!hinted && (!ref.audioProperties() ||
                                    ref.audioProperties()->sampleRate() <= 0)))) {
    stream.hint.clear();
    stream.byContent = false;
    ref = TagLib::FileRef();  // free the first parse
    stream.seek(0, Stream::Beginning);
    ref = TagLib::FileRef(&stream);
  }
  if (stream.oversized) return "oversized";
  if (ref.isNull()) return "unreadable";
  auto *file = ref.file();

  // TagLib takes any bytes under a known extension for that format.
  const auto tags = properties(file);
  const auto *audio = ref.audioProperties();
  if (tooManyComments(file, stream) || stream.oversized) return "oversized";
  if (tags.isEmpty() && (!audio || audio->sampleRate() <= 0))
    return "unreadable";

  for (const auto &[key, values] : tags) {
    const std::string name = key.to8Bit(true);
    for (const auto &value : values) {
      const std::string text = value.to8Bit(true);
      size_t size = std::min(text.size(), kMaxText);
      // Not in the middle of a character.
      while (size > 0 && size < text.size() && (text[size] & 0xC0) == 0x80)
        --size;
      if (out.size() + name.size() + size > kMaxAllText) return "oversized";
      put(out, 'P', name, text.data(), size);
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
  if (stream.failed) return "unreadable";

  // Past a limit while parsing, whatever TagLib made of the exception.
  if (navis::tripped()) return "oversized";

  if (with_fingerprint) {
    // Its own CPU time, and a limit here costs the fingerprint, not the tags.
    navis::renew();
    const size_t tagged = out.size();
    try {
      std::string format, sample;
      stream.allowWholeFile();
      // A read cut short by a limit or an error leaves a sample that would not
      // match the next time: no fingerprint then, the tags stay.
      if (navis::fingerprintInput(stream, format, sample) &&
          !stream.oversized && !stream.failed && !navis::tripped())
        put(out, 'F', format, sample.data(), sample.size());
    } catch (const std::bad_alloc &) {
      out.resize(tagged);
    }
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

// One read: everything but what it returns is made and freed under one Guard.
uint8_t *read(Handle file, const Name::value_type *name, int64_t size,
              int64_t max_cover, int fingerprint, size_t *length) {
  std::string out;
  const char *error = nullptr;
  bool parsed = false;
  {
    const navis::Guard guard;
    try {
      Stream stream(file, name, size);
      error = parse(out, stream, max_cover, fingerprint != 0);
      parsed = true;
    } catch (const std::bad_alloc &) {
    }
    if (!parsed) error = navis::tripped() ? "oversized" : "internal";
    // Freed here, so that nothing of the read is left counted.
    if (error) std::string().swap(out);
  }
  return error ? failure(error, length) : finish(out, length);
}

#ifndef _WIN32
uint8_t *readDescriptor(int fd, const char *name, int64_t max_cover,
                        int fingerprint, size_t *length) {
  struct stat info {};
  if (fstat(fd, &info) != 0) return failure("open", length);
  if (!S_ISREG(info.st_mode)) return failure("type", length);
  return read(fd, name, info.st_size, max_cover, fingerprint, length);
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
    wide.resize(static_cast<size_t>(size) - 1);
    // Past MAX_PATH only the prefixed form opens, and it takes an absolute
    // path as it stands: resolve "." and "..", "/" and a relative start first.
    if (wide.compare(0, 4, L"\\\\?\\") != 0) {
      const DWORD room = GetFullPathNameW(wide.c_str(), 0, nullptr, nullptr);
      if (room == 0) return failure("open", length);
      std::wstring full(room, L'\0');
      full.resize(GetFullPathNameW(wide.c_str(), room, &full[0], nullptr));
      if (full.size() >= MAX_PATH) {
        if (full.compare(0, 2, L"\\\\") == 0)
          wide = L"\\\\?\\UNC\\" + full.substr(2);
        else
          wide = L"\\\\?\\" + full;
      }
    }
    const DWORD attributes = GetFileAttributesW(wide.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES) return failure("open", length);
    if (attributes & FILE_ATTRIBUTE_DIRECTORY) return failure("type", length);
    // Others may write, rename and delete while this reads.
    const HANDLE file = CreateFileW(
        wide.c_str(), GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
        OPEN_EXISTING, 0, nullptr);
    if (file == INVALID_HANDLE_VALUE) return failure("open", length);
    const Owned owned{file};
    LARGE_INTEGER bytes;
    if (GetFileType(file) != FILE_TYPE_DISK || !GetFileSizeEx(file, &bytes))
      return failure("type", length);
    return read(file, wide.c_str(), bytes.QuadPart, max_cover, fingerprint,
                length);
#else
    // O_NONBLOCK: opening a FIFO must not hang before it is refused.
    const int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return failure("open", length);
    const Owned owned{fd};
    return readDescriptor(fd, path, max_cover, fingerprint, length);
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
    return readDescriptor(fd, name, max_cover, fingerprint, length);
#endif
  } catch (...) {
    return failure("internal", length);
  }
}

void navis_tags_free(uint8_t *buffer) { std::free(buffer); }

}  // extern "C"
