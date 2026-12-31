#ifndef RUNNER_PNG_OCR_H_
#define RUNNER_PNG_OCR_H_

#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.Imaging.h>
#include <winrt/Windows.Media.Ocr.h>
#include <winrt/Windows.Storage.Streams.h>

#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

namespace png_ocr {

struct Response {
  const char* code;
  const char* message;
  std::string text;
};

inline uint32_t ReadBigEndian(const uint8_t* p) {
  return (uint32_t{p[0]} << 24) | (uint32_t{p[1]} << 16) |
         (uint32_t{p[2]} << 8) | p[3];
}

// Only called on a fresh worker thread. No Flutter, HWND or clipboard access.
inline Response Recognize(const std::vector<uint8_t>& png) {
  using namespace winrt::Windows::Graphics::Imaging;
  using namespace winrt::Windows::Storage::Streams;
  using winrt::Windows::Media::Ocr::OcrEngine;

  constexpr uint8_t kHeader[] = {137, 80, 78, 71, 13, 10, 26, 10,
                                 0, 0, 0, 13, 'I', 'H', 'D', 'R'};
  const Response invalid{"invalid_png", "Cannot decode PNG.", {}};
  const Response large{"too_large", "PNG exceeds OCR limits.", {}};
  const Response unavailable{"ocr_unavailable", "Windows OCR is unavailable.", {}};
  if (png.size() < 33 || std::memcmp(png.data(), kHeader, sizeof(kHeader))) {
    return invalid;
  }
  const auto width = ReadBigEndian(png.data() + 16);
  const auto height = ReadBigEndian(png.data() + 20);
  if (!width || !height) {
    return invalid;
  }
  if (width > 8192 || height > 8192 || uint64_t{width} * height > 16777216) {
    return large;
  }

  try {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    struct Apartment {
      ~Apartment() { winrt::uninit_apartment(); }
    } apartment;

    const auto limit = OcrEngine::MaxImageDimension();
    if (width > limit || height > limit) {
      return large;
    }
    const auto engine = OcrEngine::TryCreateFromUserProfileLanguages();
    if (!engine) {
      return unavailable;
    }

    SoftwareBitmap bitmap{nullptr};
    try {
      InMemoryRandomAccessStream stream;
      DataWriter writer(stream);
      writer.WriteBytes(png);
      writer.StoreAsync().get();
      writer.DetachStream();
      stream.Seek(0);
      const auto decoder = BitmapDecoder::CreateAsync(
          BitmapDecoder::PngDecoderId(), stream).get();
      if (decoder.PixelWidth() != width || decoder.PixelHeight() != height) {
        return invalid;
      }
      bitmap = decoder.GetSoftwareBitmapAsync(BitmapPixelFormat::Bgra8,
                                              BitmapAlphaMode::Ignore).get();
    } catch (...) {
      return invalid;
    }

    try {
      const auto recognized = engine.RecognizeAsync(bitmap).get();
      return {nullptr, nullptr, winrt::to_string(recognized.Text())};
    } catch (...) {
      return {"ocr_failed", "Windows OCR failed.", {}};
    }
  } catch (...) {
    return unavailable;
  }
}

}  // namespace png_ocr

#endif  // RUNNER_PNG_OCR_H_
