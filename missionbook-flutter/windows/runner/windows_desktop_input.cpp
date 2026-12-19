#include "windows_desktop_input.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <atomic>
#include <cstdint>
#include <cstring>

#include "utils.h"

namespace {

constexpr size_t kMaxClipboardImageBytes = 25 * 1024 * 1024;

std::string WideToUtf8(const wchar_t* input, int length = -1) {
  if (!input || (length == 0)) return {};
  const int needed =
      WideCharToMultiByte(CP_UTF8, 0, input, length, nullptr, 0, nullptr, nullptr);
  if (needed <= 0) return {};
  std::string out(static_cast<size_t>(needed), '\0');
  WideCharToMultiByte(CP_UTF8, 0, input, length, out.data(), needed, nullptr,
                      nullptr);
  if (length == -1 && !out.empty() && out.back() == '\0') {
    out.pop_back();
  }
  return out;
}

std::vector<std::string> ExtractDropFiles(HDROP drop) {
  std::vector<std::string> paths;
  if (!drop) return paths;
  const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; ++i) {
    const UINT len = DragQueryFileW(drop, i, nullptr, 0);
    if (len == 0) continue;
    std::wstring buf(len + 1, L'\0');
    const UINT copied = DragQueryFileW(drop, i, buf.data(), len + 1);
    if (copied == 0) continue;
    buf.resize(copied);
    const DWORD attrs = GetFileAttributesW(buf.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES) continue;
    if ((attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) continue;
    std::string utf8 = WideToUtf8(buf.c_str(), static_cast<int>(buf.size()));
    if (!utf8.empty()) {
      paths.push_back(std::move(utf8));
    }
  }
  return paths;
}

bool HasFormat(IDataObject* data, CLIPFORMAT format) {
  if (!data) return false;
  FORMATETC etc{format, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
  return data->QueryGetData(&etc) == S_OK;
}

std::vector<std::string> ReadDropPathsFromDataObject(IDataObject* data) {
  FORMATETC etc{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
  STGMEDIUM medium{};
  if (FAILED(data->GetData(&etc, &medium))) return {};
  std::vector<std::string> paths;
  if (medium.tymed == TYMED_HGLOBAL && medium.hGlobal) {
    paths = ExtractDropFiles(reinterpret_cast<HDROP>(medium.hGlobal));
  }
  ReleaseStgMedium(&medium);
  return paths;
}

std::string ReadUnicodeTextFromDataObject(IDataObject* data) {
  FORMATETC etc{CF_UNICODETEXT, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
  STGMEDIUM medium{};
  if (FAILED(data->GetData(&etc, &medium))) return {};
  std::string result;
  if (medium.tymed == TYMED_HGLOBAL && medium.hGlobal) {
    const void* locked = GlobalLock(medium.hGlobal);
    if (locked) {
      const size_t max_bytes = GlobalSize(medium.hGlobal);
      const wchar_t* wide = reinterpret_cast<const wchar_t*>(locked);
      const size_t max_chars = max_bytes / sizeof(wchar_t);
      size_t len = 0;
      while (len < max_chars && wide[len] != L'\0') {
        ++len;
      }
      result = WideToUtf8(wide, static_cast<int>(len));
      GlobalUnlock(medium.hGlobal);
    }
  }
  ReleaseStgMedium(&medium);
  return result;
}

struct ClipboardGuard {
  explicit ClipboardGuard(HWND hwnd) : open(OpenClipboard(hwnd) != FALSE) {}
  ~ClipboardGuard() {
    if (open) CloseClipboard();
  }
  bool open = false;
};

bool BuildBmpFromDib(const uint8_t* dib_data, size_t dib_size,
                     std::vector<uint8_t>* out_bmp) {
  if (!dib_data || dib_size < sizeof(BITMAPINFOHEADER)) return false;
  BITMAPINFOHEADER bih{};
  std::memcpy(&bih, dib_data, sizeof(bih));
  if (bih.biSize < sizeof(BITMAPINFOHEADER) || bih.biSize > dib_size) {
    return false;
  }

  uint32_t palette_bytes = 0;
  if (bih.biClrUsed > 0) {
    palette_bytes = bih.biClrUsed * 4;
  } else if (bih.biBitCount <= 8) {
    palette_bytes = (1u << bih.biBitCount) * 4;
  } else if (bih.biCompression == BI_BITFIELDS &&
             bih.biSize == sizeof(BITMAPINFOHEADER)) {
    palette_bytes = 12;
  }

  const uint64_t offset =
      static_cast<uint64_t>(sizeof(BITMAPFILEHEADER)) + bih.biSize +
      palette_bytes;
  const uint64_t total =
      static_cast<uint64_t>(sizeof(BITMAPFILEHEADER)) + dib_size;
  if (total > kMaxClipboardImageBytes || offset > total) {
    return false;
  }

  BITMAPFILEHEADER bfh{};
  bfh.bfType = 0x4D42;  // 'BM'
  bfh.bfSize = static_cast<DWORD>(total);
  bfh.bfOffBits = static_cast<DWORD>(offset);

  out_bmp->resize(static_cast<size_t>(total));
  std::memcpy(out_bmp->data(), &bfh, sizeof(bfh));
  std::memcpy(out_bmp->data() + sizeof(bfh), dib_data, dib_size);
  return true;
}

}  // namespace

class WindowsDesktopInput::DropTarget final : public IDropTarget {
 public:
  explicit DropTarget(WindowsDesktopInput* owner) : owner_(owner) {}

  void Detach() { owner_ = nullptr; }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppv_object) override {
    if (!ppv_object) return E_POINTER;
    if (riid == IID_IUnknown || riid == IID_IDropTarget) {
      *ppv_object = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    *ppv_object = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(++ref_count_);
  }

  ULONG STDMETHODCALLTYPE Release() override {
    const LONG count = --ref_count_;
    if (count == 0) {
      delete this;
    }
    return static_cast<ULONG>(count);
  }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data_obj, DWORD key_state,
                                      POINTL pt, DWORD* effect) override {
    if (owner_) {
      owner_->HandleDragEnter(data_obj, key_state, pt, effect);
    } else if (effect) {
      *effect = DROPEFFECT_NONE;
    }
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragOver(DWORD key_state, POINTL pt,
                                     DWORD* effect) override {
    if (owner_) {
      owner_->HandleDragOver(key_state, pt, effect);
    } else if (effect) {
      *effect = DROPEFFECT_NONE;
    }
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragLeave() override {
    if (owner_) {
      owner_->HandleDragLeave();
    }
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data_obj, DWORD key_state,
                                 POINTL pt, DWORD* effect) override {
    if (owner_) {
      owner_->HandleDrop(data_obj, key_state, pt, effect);
    } else if (effect) {
      *effect = DROPEFFECT_NONE;
    }
    return S_OK;
  }

 private:
  std::atomic<LONG> ref_count_{1};
  WindowsDesktopInput* owner_ = nullptr;
};

WindowsDesktopInput::WindowsDesktopInput(HWND view_hwnd, HWND top_hwnd,
                                         flutter::BinaryMessenger* messenger)
    : view_hwnd_(view_hwnd),
      channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "mission_book/desktop_input",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "readClipboard") {
      result->Success(ReadClipboard());
    } else {
      result->NotImplemented();
    }
  });

  drop_target_ = new DropTarget(this);
  HRESULT hr = view_hwnd_ ? RegisterDragDrop(view_hwnd_, drop_target_) : E_FAIL;
  if (SUCCEEDED(hr)) {
    registered_hwnd_ = view_hwnd_;
    AppendDebugLog("desktop_input RegisterDragDrop ok on view_hwnd");
  } else if (hr == DRAGDROP_E_ALREADYREGISTERED && top_hwnd != nullptr &&
             top_hwnd != view_hwnd_) {
    AppendDebugLog(
        "desktop_input view_hwnd already registered; falling back to top_hwnd");
    hr = RegisterDragDrop(top_hwnd, drop_target_);
    if (SUCCEEDED(hr)) {
      registered_hwnd_ = top_hwnd;
      AppendDebugLog("desktop_input RegisterDragDrop ok on top_hwnd");
    } else {
      AppendDebugLog("desktop_input RegisterDragDrop failed on top_hwnd");
    }
  } else {
    AppendDebugLog("desktop_input RegisterDragDrop failed");
  }
}

WindowsDesktopInput::~WindowsDesktopInput() {
  if (drop_target_) {
    drop_target_->Detach();
  }
  if (registered_hwnd_) {
    RevokeDragDrop(registered_hwnd_);
    registered_hwnd_ = nullptr;
  }
  if (drop_target_) {
    drop_target_->Release();
    drop_target_ = nullptr;
  }
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
  }
}

std::pair<double, double> WindowsDesktopInput::ToLogicalClientPoint(
    POINTL screen_pt) const {
  POINT client{screen_pt.x, screen_pt.y};
  if (view_hwnd_) {
    ScreenToClient(view_hwnd_, &client);
  }
  const UINT dpi = view_hwnd_ ? GetDpiForWindow(view_hwnd_) : 96;
  const double scale = dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
  return {static_cast<double>(client.x) / scale,
          static_cast<double>(client.y) / scale};
}

void WindowsDesktopInput::EmitDragEvent(
    const std::string& method, POINTL pt, DWORD key_state, bool has_files,
    bool has_text, const std::vector<std::string>* paths,
    const std::string* text) {
  if (!channel_) return;
  const auto [x, y] = ToLogicalClientPoint(pt);
  flutter::EncodableMap args;
  args[flutter::EncodableValue("x")] = flutter::EncodableValue(x);
  args[flutter::EncodableValue("y")] = flutter::EncodableValue(y);
  args[flutter::EncodableValue("shiftPressed")] =
      flutter::EncodableValue((key_state & MK_SHIFT) != 0);
  args[flutter::EncodableValue("hasFiles")] =
      flutter::EncodableValue(has_files);
  args[flutter::EncodableValue("hasText")] = flutter::EncodableValue(has_text);
  if (paths) {
    flutter::EncodableList list;
    list.reserve(paths->size());
    for (const auto& path : *paths) {
      list.push_back(flutter::EncodableValue(path));
    }
    args[flutter::EncodableValue("paths")] = flutter::EncodableValue(list);
  }
  if (text) {
    args[flutter::EncodableValue("text")] = flutter::EncodableValue(*text);
  }
  channel_->InvokeMethod(method,
                         std::make_unique<flutter::EncodableValue>(args));
}

void WindowsDesktopInput::HandleDragEnter(IDataObject* data, DWORD key_state,
                                          POINTL pt, DWORD* effect) {
  drag_has_files_ = HasFormat(data, CF_HDROP);
  drag_has_text_ = HasFormat(data, CF_UNICODETEXT);
  const bool accepted = drag_has_files_ || drag_has_text_;
  if (effect) {
    *effect = accepted ? DROPEFFECT_COPY : DROPEFFECT_NONE;
  }
  if (accepted) {
    EmitDragEvent("dragEnter", pt, key_state, drag_has_files_, drag_has_text_);
  }
}

void WindowsDesktopInput::HandleDragOver(DWORD key_state, POINTL pt,
                                         DWORD* effect) {
  const bool accepted = drag_has_files_ || drag_has_text_;
  if (effect) {
    *effect = accepted ? DROPEFFECT_COPY : DROPEFFECT_NONE;
  }
  if (accepted) {
    EmitDragEvent("dragOver", pt, key_state, drag_has_files_, drag_has_text_);
  }
}

void WindowsDesktopInput::HandleDragLeave() {
  const bool was_active = drag_has_files_ || drag_has_text_;
  drag_has_files_ = false;
  drag_has_text_ = false;
  if (was_active && channel_) {
    channel_->InvokeMethod("dragLeave", nullptr);
  }
}

void WindowsDesktopInput::HandleDrop(IDataObject* data, DWORD key_state,
                                     POINTL pt, DWORD* effect) {
  std::vector<std::string> paths;
  std::string text;
  if (HasFormat(data, CF_HDROP)) {
    paths = ReadDropPathsFromDataObject(data);
  }
  if (paths.empty() && HasFormat(data, CF_UNICODETEXT)) {
    text = ReadUnicodeTextFromDataObject(data);
  }
  const bool accepted = !paths.empty() || !text.empty();
  if (effect) {
    *effect = accepted ? DROPEFFECT_COPY : DROPEFFECT_NONE;
  }
  drag_has_files_ = false;
  drag_has_text_ = false;
  if (accepted) {
    EmitDragEvent("drop", pt, key_state, !paths.empty(), !text.empty(),
                  paths.empty() ? nullptr : &paths,
                  text.empty() ? nullptr : &text);
  } else if (channel_) {
    channel_->InvokeMethod("dragLeave", nullptr);
  }
}

flutter::EncodableValue WindowsDesktopInput::ReadClipboard() const {
  flutter::EncodableMap none;
  none[flutter::EncodableValue("type")] = flutter::EncodableValue("none");

  ClipboardGuard guard(view_hwnd_);
  if (!guard.open) {
    return flutter::EncodableValue(none);
  }

  if (IsClipboardFormatAvailable(CF_HDROP)) {
    HANDLE handle = GetClipboardData(CF_HDROP);
    if (handle) {
      const auto paths = ExtractDropFiles(reinterpret_cast<HDROP>(handle));
      if (!paths.empty()) {
        flutter::EncodableList list;
        list.reserve(paths.size());
        for (const auto& path : paths) {
          list.push_back(flutter::EncodableValue(path));
        }
        flutter::EncodableMap result;
        result[flutter::EncodableValue("type")] =
            flutter::EncodableValue("files");
        result[flutter::EncodableValue("paths")] =
            flutter::EncodableValue(list);
        return flutter::EncodableValue(result);
      }
    }
  }

  static const UINT png_format = RegisterClipboardFormatW(L"PNG");
  if (png_format != 0 && IsClipboardFormatAvailable(png_format)) {
    HANDLE handle = GetClipboardData(png_format);
    if (handle) {
      const size_t size = GlobalSize(handle);
      if (size > 0 && size <= kMaxClipboardImageBytes) {
        const void* ptr = GlobalLock(handle);
        if (ptr) {
          const auto* begin = reinterpret_cast<const uint8_t*>(ptr);
          std::vector<uint8_t> bytes(begin, begin + size);
          GlobalUnlock(handle);
          flutter::EncodableMap result;
          result[flutter::EncodableValue("type")] =
              flutter::EncodableValue("image");
          result[flutter::EncodableValue("extension")] =
              flutter::EncodableValue("png");
          result[flutter::EncodableValue("bytes")] =
              flutter::EncodableValue(std::move(bytes));
          return flutter::EncodableValue(result);
        }
      }
    }
  }

  if (IsClipboardFormatAvailable(CF_DIB)) {
    HANDLE handle = GetClipboardData(CF_DIB);
    if (handle) {
      const size_t size = GlobalSize(handle);
      if (size >= sizeof(BITMAPINFOHEADER) && size <= kMaxClipboardImageBytes) {
        const void* ptr = GlobalLock(handle);
        if (ptr) {
          std::vector<uint8_t> bmp;
          const bool ok =
              BuildBmpFromDib(reinterpret_cast<const uint8_t*>(ptr), size, &bmp);
          GlobalUnlock(handle);
          if (ok) {
            flutter::EncodableMap result;
            result[flutter::EncodableValue("type")] =
                flutter::EncodableValue("image");
            result[flutter::EncodableValue("extension")] =
                flutter::EncodableValue("bmp");
            result[flutter::EncodableValue("bytes")] =
                flutter::EncodableValue(std::move(bmp));
            return flutter::EncodableValue(result);
          }
        }
      }
    }
  }

  return flutter::EncodableValue(none);
}
