#include "windows_screen_capture.h"

#include <dwmapi.h>
#include <objidl.h>
#include <gdiplus.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <limits>
#include <string>
#include <utility>
#include <vector>

#include <flutter_windows.h>

namespace {
constexpr auto kCapsuleClass = L"MissionBook.CaptureCapsule";
constexpr auto kSelectionClass = L"MissionBook.ScreenSelection";
constexpr auto kPreviewClass = L"MissionBook.CapturePreview";

// Colors aligned with AssistantNativeTheme / AppColors.
constexpr COLORREF kCard = RGB(255, 255, 255);
constexpr COLORREF kGreen = RGB(36, 77, 61);
constexpr COLORREF kGreenSoft = RGB(238, 242, 236);
constexpr COLORREF kHairline = RGB(224, 229, 221);
constexpr COLORREF kTextPrimary = RGB(40, 46, 42);
constexpr COLORREF kTextSecondary = RGB(98, 106, 100);
constexpr COLORREF kDisabledBg = RGB(240, 242, 238);
constexpr COLORREF kDisabledText = RGB(142, 150, 144);
constexpr COLORREF kWhite = RGB(255, 255, 255);
constexpr COLORREF kBlack = RGB(0, 0, 0);

constexpr std::size_t kMaxAttachmentBytes = 4 * 1024 * 1024;
constexpr long long kMaxFramePixels = 40000000;
constexpr int kMaxScrollFrames = 12;
constexpr int kMaxScrollHeight = 20000;
constexpr int kScrollWidth = 1440;
constexpr DWORD kHideBeforeCaptureMs = 120;
constexpr UINT_PTR kStatusTimer = 1;
constexpr UINT kStatusDurationMs = 3500;

int Width(const RECT& rect) { return rect.right - rect.left; }
int Height(const RECT& rect) { return rect.bottom - rect.top; }
RECT BoxAt(int x, int y, int w, int h) { return {x, y, x + w, y + h}; }

class GdiplusScope {
 public:
  GdiplusScope() {
    Gdiplus::GdiplusStartupInput init;
    ok_ = Gdiplus::GdiplusStartup(&token_, &init, nullptr) == Gdiplus::Ok;
  }
  ~GdiplusScope() {
    if (ok_) Gdiplus::GdiplusShutdown(token_);
  }
  GdiplusScope(const GdiplusScope&) = delete;
  GdiplusScope& operator=(const GdiplusScope&) = delete;
  bool ok() const { return ok_; }

 private:
  ULONG_PTR token_ = 0;
  bool ok_ = false;
};

struct Frame {
  Frame() = default;
  Frame(const Frame&) = delete;
  Frame& operator=(const Frame&) = delete;
  ~Frame() { Reset(); }

  void Reset() {
    if (dc) DeleteDC(std::exchange(dc, nullptr));
    if (bitmap) DeleteObject(std::exchange(bitmap, nullptr));
    pixels = nullptr;
    width = 0;
    height = 0;
  }

  bool Read(const RECT& bounds) {
    Reset();
    width = Width(bounds);
    height = Height(bounds);
    if (width <= 0 || height <= 0 ||
        static_cast<long long>(width) * height > kMaxFramePixels) {
      return false;
    }
    HDC screen = GetDC(nullptr);
    if (!screen) return false;
    dc = CreateCompatibleDC(screen);
    BITMAPINFO info{};
    auto& header = info.bmiHeader;
    header.biSize = sizeof(header);
    header.biWidth = width;
    header.biHeight = -height;
    header.biPlanes = 1;
    header.biBitCount = 32;
    header.biCompression = BI_RGB;
    void* buffer = nullptr;
    bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &buffer,
                              nullptr, 0);
    pixels = static_cast<std::uint8_t*>(buffer);
    const bool ok = dc && bitmap && SelectObject(dc, bitmap) &&
        BitBlt(dc, 0, 0, width, height, screen, bounds.left, bounds.top,
               SRCCOPY | CAPTUREBLT);
    GdiFlush();
    ReleaseDC(nullptr, screen);
    if (!ok) Reset();
    return ok;
  }

  HDC dc = nullptr;
  HBITMAP bitmap = nullptr;
  std::uint8_t* pixels = nullptr;
  int width = 0;
  int height = 0;
};

std::vector<std::uint8_t> EncodeSelection(const std::uint8_t* pixels,
                                          int stride_width,
                                          const RECT& crop) {
  GdiplusScope gdiplus;
  if (!gdiplus.ok()) return {};
  const int width = Width(crop);
  const int height = Height(crop);
  if (width <= 0 || height <= 0) return {};
  const std::size_t row_bytes = static_cast<std::size_t>(width) * 4;
  const std::size_t stride = static_cast<std::size_t>(stride_width) * 4;
  const auto* first =
      pixels + static_cast<std::size_t>(crop.top) * stride + crop.left * 4;
  std::vector<std::uint8_t> cropped;
  if (width != stride_width) {
    cropped.resize(row_bytes * height);
    for (int row = 0; row < height; ++row) {
      std::copy_n(first + row * stride, row_bytes,
                  cropped.data() + row * row_bytes);
    }
    first = cropped.data();
  }
  Gdiplus::Bitmap source(width, height, width * 4, PixelFormat32bppRGB,
                         const_cast<BYTE*>(first));
  constexpr CLSID jpeg_encoder = {
      0x557cf401, 0x1a04, 0x11d3, {0x9a, 0x73, 0, 0, 0xf8, 0x1e, 0xf3, 0x2e}};
  for (int edge : {20000, 14000, 8192, 4800, 3200, 2200, 1600, 1000}) {
    const int longest = std::max(width, height);
    const double scale = std::min(1.0, static_cast<double>(edge) / longest);
    const int w = std::max(1, static_cast<int>(width * scale));
    const int h = std::max(1, static_cast<int>(height * scale));
    Gdiplus::Bitmap output(w, h, PixelFormat32bppRGB);
    {
      Gdiplus::Graphics graphics(&output);
      graphics.SetInterpolationMode(Gdiplus::InterpolationModeHighQualityBicubic);
      if (graphics.DrawImage(&source, Gdiplus::Rect(0, 0, w, h), 0, 0, width,
                             height, Gdiplus::UnitPixel) != Gdiplus::Ok) {
        continue;
      }
    }
    IStream* stream = nullptr;
    if (FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream))) return {};
    ULONG quality = 88;
    Gdiplus::EncoderParameters options{};
    options.Count = 1;
    options.Parameter[0] = {Gdiplus::EncoderQuality, 1,
                            Gdiplus::EncoderParameterValueTypeLong, &quality};
    std::vector<std::uint8_t> bytes;
    STATSTG stat{};
    if (output.Save(stream, &jpeg_encoder, &options) == Gdiplus::Ok &&
        SUCCEEDED(stream->Stat(&stat, STATFLAG_NONAME)) &&
        stat.cbSize.QuadPart > 0 &&
        static_cast<std::size_t>(stat.cbSize.QuadPart) <= kMaxAttachmentBytes) {
      bytes.resize(static_cast<std::size_t>(stat.cbSize.QuadPart));
      ULONG read = 0;
      LARGE_INTEGER origin{};
      if (FAILED(stream->Seek(origin, STREAM_SEEK_SET, nullptr)) ||
          FAILED(stream->Read(bytes.data(), static_cast<ULONG>(bytes.size()),
                              &read)) ||
          read != bytes.size()) {
        bytes.clear();
      }
    }
    stream->Release();
    if (!bytes.empty()) return bytes;
  }
  return {};
}

void DrawRoundedRect(HDC dc,
                     const RECT& rect,
                     int radius,
                     COLORREF fill,
                     bool with_border = false,
                     COLORREF border_color = kHairline) {
  HBRUSH brush = CreateSolidBrush(fill);
  HPEN pen = with_border ? CreatePen(PS_SOLID, 1, border_color) : nullptr;
  const auto prior_brush = SelectObject(dc, brush);
  const auto prior_pen =
      SelectObject(dc, pen ? static_cast<HGDIOBJ>(pen) : GetStockObject(NULL_PEN));
  RoundRect(dc, rect.left, rect.top, rect.right, rect.bottom, radius, radius);
  SelectObject(dc, prior_pen);
  SelectObject(dc, prior_brush);
  if (pen) DeleteObject(pen);
  DeleteObject(brush);
}

// Manual step-by-step scroll stitcher with exact undo history.
class ScrollImage {
 public:
  enum class AppendResult { unchanged, joined, ambiguous, limit };

  void Begin(const Frame& frame, const RECT& crop) {
    history_.clear();
    width_ = std::min(kScrollWidth, Width(crop));
    frame_height_ = std::min(kMaxScrollHeight, Height(crop));
    previous_ = Sample(frame, crop);
    stitched_ = previous_;
    frames_ = 1;
  }

  AppendResult Append(const Frame& frame, const RECT& crop) {
    if (frames_ >= kMaxScrollFrames) return AppendResult::limit;
    auto next = Sample(frame, crop);
    if (next == previous_) return AppendResult::unchanged;
    const int sample_step = std::max(1, width_ / 48);
    auto row_score = [&](int old_y, int new_y) {
      int total = 0;
      int samples = 0;
      for (int x = sample_step / 2; x < width_; x += sample_step) {
        const auto a = (static_cast<std::size_t>(old_y) * width_ + x) * 4;
        const auto b = (static_cast<std::size_t>(new_y) * width_ + x) * 4;
        for (std::size_t channel = 0; channel < 3; ++channel) {
          total +=
              std::abs(static_cast<int>(previous_[a + channel]) - next[b + channel]);
        }
        ++samples;
      }
      return static_cast<double>(total) / samples;
    };
    int top = 0;
    while (top < frame_height_ / 3 && row_score(top, top) < 1) ++top;
    int bottom = 0;
    while (bottom < frame_height_ / 3 &&
           row_score(frame_height_ - bottom - 1, frame_height_ - bottom - 1) < 1) {
      ++bottom;
    }
    const int content = frame_height_ - top - bottom;
    if (content < 24) return AppendResult::ambiguous;
    double aligned = 0;
    for (int y = top; y < frame_height_ - bottom;
         y += std::max(1, content / 32)) {
      aligned = std::max(aligned, row_score(y, y));
    }
    if (aligned < 2) return AppendResult::unchanged;
    std::vector<double> scores(content * 4 / 5 + 1,
                               std::numeric_limits<double>::infinity());
    for (int shift = 1; shift < static_cast<int>(scores.size()); ++shift) {
      const int overlap = content - shift;
      double score = 0;
      for (int row = 0; row < 32; ++row) {
        const int y = top + row * (overlap - 1) / 31;
        score += row_score(y + shift, y);
      }
      scores[shift] = score / 32;
    }
    const auto winner = std::min_element(scores.begin() + 1, scores.end());
    const int shift = static_cast<int>(winner - scores.begin());
    double alternative = std::numeric_limits<double>::infinity();
    for (int i = 1; i < static_cast<int>(scores.size()); ++i) {
      if (std::abs(i - shift) > 3) {
        alternative = std::min(alternative, scores[i]);
      }
    }
    if (*winner >= 10 || alternative <= *winner + 1 || aligned <= *winner + 2) {
      return AppendResult::ambiguous;
    }
    if (height() + shift > kMaxScrollHeight) return AppendResult::limit;

    const auto bytes_per_row = static_cast<std::size_t>(width_) * 4;
    const auto trim_bytes = bytes_per_row * bottom;
    UndoEntry entry;
    entry.kept_size = stitched_.size() - trim_bytes;
    if (trim_bytes > 0) {
      entry.trimmed_tail.assign(stitched_.end() - trim_bytes, stitched_.end());
    }
    entry.previous = previous_;
    history_.push_back(std::move(entry));

    stitched_.resize(stitched_.size() - trim_bytes);
    const auto tail = bytes_per_row * (frame_height_ - bottom - shift);
    stitched_.insert(stitched_.end(), next.begin() + tail, next.end());
    previous_ = std::move(next);
    ++frames_;
    return AppendResult::joined;
  }

  bool CanUndo() const { return frames_ > 1 && !history_.empty(); }

  bool Undo() {
    if (!CanUndo()) return false;
    UndoEntry entry = std::move(history_.back());
    history_.pop_back();
    stitched_.resize(entry.kept_size);
    stitched_.insert(stitched_.end(), entry.trimmed_tail.begin(),
                     entry.trimmed_tail.end());
    previous_ = std::move(entry.previous);
    --frames_;
    return true;
  }

  int frames() const { return frames_; }
  int height() const { return static_cast<int>(stitched_.size() / width_ / 4); }
  std::vector<std::uint8_t> Encode() const {
    return EncodeSelection(stitched_.data(), width_, {0, 0, width_, height()});
  }

 private:
  struct UndoEntry {
    std::size_t kept_size = 0;
    std::vector<std::uint8_t> trimmed_tail;
    std::vector<std::uint8_t> previous;
  };

  std::vector<std::uint8_t> Sample(const Frame& frame, const RECT& crop) const {
    std::vector<std::uint8_t> pixels(
        static_cast<std::size_t>(width_) * frame_height_ * 4);
    for (int y = 0; y < frame_height_; ++y) {
      const auto* row = frame.pixels +
          (static_cast<std::size_t>(crop.top + y) * frame.width + crop.left) * 4;
      for (int x = 0; x < width_; ++x) {
        const int source_x = x * Width(crop) / width_;
        const auto index = (static_cast<std::size_t>(y) * width_ + x) * 4;
        std::copy_n(row + source_x * 4, 3, pixels.begin() + index);
      }
    }
    return pixels;
  }

  int width_ = 0;
  int frame_height_ = 0;
  int frames_ = 0;
  std::vector<std::uint8_t> previous_;
  std::vector<std::uint8_t> stitched_;
  std::vector<UndoEntry> history_;
};
}  // namespace

class WindowsScreenCapture::Session {
 public:
  Session() = default;
  ~Session() { Close({}); }

  void Start(HMONITOR monitor,
             HWND previous,
             RECT anchor_ball,
             int max_images,
             std::size_t max_total_bytes,
             Completion completion,
             bool dark_mode) {
    completion_ = std::move(completion);
    previous_ = previous;
    anchor_ball_ = anchor_ball;
    dark_mode_ = dark_mode;
    max_images_ = std::clamp(max_images, 0, 12);
    max_total_bytes_ = max_total_bytes;
    MONITORINFO info{sizeof(info)};
    if (!GetMonitorInfoW(monitor, &info)) {
      return Close({{}, "找不到截图所在的显示器"});
    }
    screen_ = info.rcMonitor;
    work_ = info.rcWork;
    scale_ = FlutterDesktopGetDpiForMonitor(monitor) / 96.0;
    if (max_images_ <= 0) {
      return Close({{}, "每条消息最多添加 12 个附件"});
    }
    RegisterClasses();
    if (!CreateCapsuleWindow()) {
      return Close({{}, "无法显示截图工具栏"});
    }
  }

  void Close(WindowsScreenCaptureResult result) {
    auto done = std::move(completion_);
    const HWND fg = GetForegroundWindow();
    const bool restore_focus =
        (selection_window_ && fg == selection_window_) ||
        (preview_window_ && fg == preview_window_);
    DestroySelectionWindow();
    DestroyPreviewWindow();
    if (capsule_window_) {
      KillTimer(capsule_window_, kStatusTimer);
      DestroyWindow(capsule_window_);
      capsule_window_ = nullptr;
    }
    scroll_.reset();
    preview_temp_.clear();
    batch_jpegs_.clear();
    if (restore_focus && previous_ && IsWindow(previous_) &&
        IsWindowVisible(previous_) && !IsIconic(previous_)) {
      SetForegroundWindow(previous_);
    }
    if (done) done(std::move(result));
  }

  bool active() const { return static_cast<bool>(completion_); }

 private:
  enum class CapsuleAction {
    none,
    drag,
    capture_full,
    select_area,
    start_long,
    preview_batch,
    undo_batch,
    finish_batch,
    cancel_batch,
    preview_long,
    join_next,
    undo_long,
    finish_long,
    cancel_long,
  };
  enum class SelectionDrag { none, draw, move, resize };
  enum Edge { left = 1, top = 2, right = 4, bottom = 8 };
  enum class SelectionAction { finish, cancel };
  COLORREF CardColor() const {
    return dark_mode_ ? RGB(27, 33, 29) : kCard;
  }
  COLORREF PrimaryColor() const {
    return dark_mode_ ? RGB(168, 207, 184) : kGreen;
  }
  COLORREF OnPrimaryColor() const {
    return dark_mode_ ? RGB(18, 35, 26) : kWhite;
  }
  COLORREF SoftColor() const {
    return dark_mode_ ? RGB(38, 51, 43) : kGreenSoft;
  }
  COLORREF HairlineColor() const {
    return dark_mode_ ? RGB(51, 58, 52) : kHairline;
  }
  COLORREF TextPrimaryColor() const {
    return dark_mode_ ? RGB(231, 235, 230) : kTextPrimary;
  }
  COLORREF TextSecondaryColor() const {
    return dark_mode_ ? RGB(162, 170, 163) : kTextSecondary;
  }
  COLORREF DisabledBgColor() const {
    return dark_mode_ ? RGB(43, 49, 44) : kDisabledBg;
  }
  COLORREF DisabledTextColor() const {
    return dark_mode_ ? RGB(121, 129, 122) : kDisabledText;
  }

  enum class PreviewAction { prev, next, move_left, move_right, remove, close };

  struct CapsuleTool {
    RECT rect;
    CapsuleAction action;
    std::wstring label;
    bool primary = false;
    bool enabled = true;
  };
  struct SelectionTool {
    RECT rect;
    SelectionAction action;
    const wchar_t* label;
  };
  struct PreviewTool {
    RECT rect;
    PreviewAction action;
    const wchar_t* label;
    bool enabled = true;
  };

  int Dp(double value) const {
    return static_cast<int>(std::lround(value * scale_));
  }

  void RegisterClasses() const {
    const auto module = GetModuleHandleW(nullptr);
    auto reg = [module](const wchar_t* name, WNDPROC proc, HCURSOR cursor) {
      WNDCLASSW klass{};
      klass.hInstance = module;
      klass.lpszClassName = name;
      klass.lpfnWndProc = proc;
      klass.hCursor = cursor;
      RegisterClassW(&klass);
    };
    reg(kCapsuleClass, &CapsuleProc, LoadCursorW(nullptr, IDC_ARROW));
    reg(kSelectionClass, &SelectionProc, LoadCursorW(nullptr, IDC_CROSS));
    reg(kPreviewClass, &PreviewProc, LoadCursorW(nullptr, IDC_ARROW));
  }

  std::size_t SumBatchBytes() const {
    std::size_t sum = 0;
    for (const auto& bytes : batch_jpegs_) sum += bytes.size();
    return sum;
  }

  bool AddBatchImage(std::vector<std::uint8_t> jpeg) {
    if (jpeg.empty()) {
      ShowStatus(L"截图保存失败，请重试");
      return false;
    }
    if (static_cast<int>(batch_jpegs_.size()) >= max_images_) {
      ShowStatus(L"本批最多还能加入 " + std::to_wstring(max_images_) + L" 张截图");
      return false;
    }
    if (jpeg.size() > kMaxAttachmentBytes) {
      ShowStatus(L"单张截图不能超过 4 MiB，请缩小选区后重试");
      return false;
    }
    if (SumBatchBytes() + jpeg.size() > max_total_bytes_) {
      ShowStatus(L"本条消息附件合计不能超过 24 MiB");
      return false;
    }
    batch_jpegs_.push_back(std::move(jpeg));
    return true;
  }

  void ShowStatus(const std::wstring& message) {
    status_text_ = message;
    if (capsule_window_) {
      ResizeCapsule(false);
      InvalidateRect(capsule_window_, nullptr, FALSE);
      SetTimer(capsule_window_, kStatusTimer, kStatusDurationMs, nullptr);
    }
  }

  void ClearStatus() {
    if (status_text_.empty()) return;
    status_text_.clear();
    if (capsule_window_) {
      KillTimer(capsule_window_, kStatusTimer);
      ResizeCapsule(false);
      InvalidateRect(capsule_window_, nullptr, FALSE);
    }
  }

  // ---- Capsule Window ----

  struct CapsuleGrid {
    int pad;
    int gap;
    int cell_width;
    int cell_height;

    int width() const { return 2 * pad + 4 * cell_width + 3 * gap; }
    int height() const { return 2 * pad + 2 * cell_height + gap; }

    RECT cell(int column, int row, int span = 1) const {
      return BoxAt(pad + column * (cell_width + gap),
                   pad + row * (cell_height + gap),
                   span * cell_width + (span - 1) * gap, cell_height);
    }
  };

  CapsuleGrid Grid() const { return {Dp(8), Dp(6), Dp(54), Dp(36)}; }

  int CapsuleWidth() const { return Grid().width(); }

  int CapsuleHeight() const {
    return Grid().height() + (status_text_.empty() ? 0 : Dp(22));
  }

  RECT SafeCapsuleWork() const {
    RECT safe = work_;
    InflateRect(&safe, -Dp(8), -Dp(8));
    return safe;
  }

  void ClampCapsuleRect(int& x, int& y, int w, int h) const {
    const RECT safe = SafeCapsuleWork();
    x = std::clamp(x, static_cast<int>(safe.left),
                   std::max(static_cast<int>(safe.left),
                            static_cast<int>(safe.right) - w));
    y = std::clamp(y, static_cast<int>(safe.top),
                   std::max(static_cast<int>(safe.top),
                            static_cast<int>(safe.bottom) - h));
  }

  bool CreateCapsuleWindow() {
    const auto module = GetModuleHandleW(nullptr);
    const int w = CapsuleWidth();
    const int h = CapsuleHeight();
    const RECT safe = SafeCapsuleWork();
    int x = safe.right - w - Dp(12);
    int y = safe.top + Height(safe) / 3;
    if (!IsRectEmpty(&anchor_ball_)) {
      const int gap = Dp(12);
      const int left_space = anchor_ball_.left - gap - safe.left;
      const int right_space = safe.right - anchor_ball_.right - gap;
      const int ball_center_x = (anchor_ball_.left + anchor_ball_.right) / 2;
      const int ball_center_y = (anchor_ball_.top + anchor_ball_.bottom) / 2;
      if (std::max(left_space, right_space) >= w) {
        x = left_space >= right_space ? anchor_ball_.left - gap - w
                                      : anchor_ball_.right + gap;
        y = ball_center_y - h / 2;
      } else {
        const int above = anchor_ball_.top - gap - safe.top;
        const int below = safe.bottom - anchor_ball_.bottom - gap;
        x = ball_center_x - w / 2;
        y = above >= below ? anchor_ball_.top - gap - h
                           : anchor_ball_.bottom + gap;
      }
    }
    ClampCapsuleRect(x, y, w, h);
    capsule_pos_ = {x, y};
    capsule_window_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
        kCapsuleClass,
        L"截图工具栏",
        WS_POPUP,
        x, y, w, h,
        nullptr, nullptr, module, this);
    if (!capsule_window_) return false;
    ApplyCapsuleRegion(w, h);
    ShowWindow(capsule_window_, SW_SHOWNOACTIVATE);
    UpdateWindow(capsule_window_);
    return true;
  }

  void ApplyCapsuleRegion(int w, int h) const {
    if (!capsule_window_) return;
    const int d = Dp(32);  // 16dp radius
    HRGN rgn = CreateRoundRectRgn(0, 0, w + 1, h + 1, d, d);
    if (rgn && !SetWindowRgn(capsule_window_, rgn, TRUE)) {
      DeleteObject(rgn);
    }
  }

  void ResizeCapsule(bool snap_if_near) {
    if (!capsule_window_) return;
    const int w = CapsuleWidth();
    const int h = CapsuleHeight();
    int x = capsule_pos_.x;
    int y = capsule_pos_.y;
    ClampCapsuleRect(x, y, w, h);
    if (snap_if_near) {
      const RECT safe = SafeCapsuleWork();
      const int snap = Dp(18);
      if (x - safe.left <= snap) x = safe.left;
      else if (safe.right - (x + w) <= snap) x = safe.right - w;
    }
    capsule_pos_ = {x, y};
    ApplyCapsuleRegion(w, h);
    SetWindowPos(capsule_window_, HWND_TOPMOST, x, y, w, h,
                 SWP_NOACTIVATE | SWP_NOOWNERZORDER);
  }

  void HideCapsuleForCapture() const {
    if (capsule_window_) ShowWindow(capsule_window_, SW_HIDE);
    DwmFlush();
    Sleep(kHideBeforeCaptureMs);
  }

  void ShowCapsuleAfterCapture() {
    if (!capsule_window_) return;
    ResizeCapsule(false);
    ShowWindow(capsule_window_, SW_SHOWNOACTIVATE);
    InvalidateRect(capsule_window_, nullptr, FALSE);
  }

  std::vector<CapsuleTool> CapsuleTools() const {
    const auto grid = Grid();
    std::vector<CapsuleTool> tools{
        {grid.cell(0, 0), CapsuleAction::drag, L"⠿"}};

    // Keep the drag handle and action row stationary when switching modes.
    if (long_mode_) {
      const int frames = scroll_ ? scroll_->frames() : 1;
      tools.push_back({grid.cell(1, 0, 3), CapsuleAction::join_next,
                       L"接下一屏", false, frames < kMaxScrollFrames});
      tools.push_back({grid.cell(0, 1), CapsuleAction::preview_long,
                       std::to_wstring(frames) + L" 屏"});
      tools.push_back({grid.cell(1, 1), CapsuleAction::undo_long, L"撤销",
                       false, scroll_ && scroll_->CanUndo()});
      tools.push_back({grid.cell(2, 1), CapsuleAction::finish_long, L"完成", true});
      tools.push_back({grid.cell(3, 1), CapsuleAction::cancel_long, L"×"});
      return tools;
    }

    const bool can_add = static_cast<int>(batch_jpegs_.size()) < max_images_;
    const bool has_images = !batch_jpegs_.empty();
    tools.push_back({grid.cell(1, 0), CapsuleAction::capture_full, L"截图",
                     false, can_add});
    tools.push_back({grid.cell(2, 0), CapsuleAction::select_area, L"选区",
                     false, can_add});
    tools.push_back({grid.cell(3, 0), CapsuleAction::start_long, L"长图",
                     false, can_add});
    tools.push_back({grid.cell(0, 1), CapsuleAction::preview_batch,
                     std::to_wstring(batch_jpegs_.size()) + L" 张", false,
                     has_images});
    tools.push_back({grid.cell(1, 1), CapsuleAction::undo_batch, L"撤销",
                     false, has_images});
    tools.push_back({grid.cell(2, 1), CapsuleAction::finish_batch, L"完成",
                     true, has_images});
    tools.push_back({grid.cell(3, 1), CapsuleAction::cancel_batch, L"×"});
    return tools;
  }

  void PaintCapsule() {
    PAINTSTRUCT paint{};
    HDC dc = BeginPaint(capsule_window_, &paint);
    RECT client{};
    GetClientRect(capsule_window_, &client);
    DrawRoundedRect(dc, {0, 0, Width(client), Height(client)}, Dp(32),
                    CardColor(), true, HairlineColor());

    const auto font = CreateFontW(-Dp(13), 0, 0, 0, FW_MEDIUM, FALSE, FALSE,
                                  FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                                  CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                                  DEFAULT_PITCH, L"Microsoft YaHei UI");
    const auto old_font = font ? SelectObject(dc, font) : nullptr;
    SetBkMode(dc, TRANSPARENT);

    for (auto& tool : CapsuleTools()) {
      if (tool.action == CapsuleAction::drag) {
        SetTextColor(dc, TextSecondaryColor());
      } else {
        COLORREF fill = SoftColor();
        COLORREF fg = PrimaryColor();
        if (!tool.enabled) {
          fill = DisabledBgColor();
          fg = DisabledTextColor();
        } else if (tool.primary) {
          fill = PrimaryColor();
          fg = OnPrimaryColor();
        }
        DrawRoundedRect(dc, tool.rect, Dp(12), fill);
        SetTextColor(dc, fg);
      }
      DrawTextW(dc, tool.label.c_str(), -1, &tool.rect,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    }

    if (!status_text_.empty()) {
      const auto small_font =
          CreateFontW(-Dp(11), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                      DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                      CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Microsoft YaHei UI");
      const auto prev = small_font ? SelectObject(dc, small_font) : nullptr;
      RECT text_rect{Dp(12), Height(client) - Dp(24), Width(client) - Dp(12),
                     Height(client) - Dp(4)};
      SetTextColor(dc, TextSecondaryColor());
      DrawTextW(dc, status_text_.c_str(), -1, &text_rect,
                DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
      if (small_font) {
        SelectObject(dc, prev);
        DeleteObject(small_font);
      }
    }

    if (font) {
      SelectObject(dc, old_font);
      DeleteObject(font);
    }
    EndPaint(capsule_window_, &paint);
  }

  void HandleCapsuleAction(CapsuleAction action) {
    switch (action) {
      case CapsuleAction::capture_full:
        ClearStatus();
        CaptureFullScreen();
        break;
      case CapsuleAction::select_area:
        ClearStatus();
        OpenSelection();
        break;
      case CapsuleAction::start_long:
        ClearStatus();
        StartLongCapture();
        break;
      case CapsuleAction::preview_batch:
        if (!batch_jpegs_.empty()) OpenPreview(false);
        break;
      case CapsuleAction::undo_batch:
        if (!batch_jpegs_.empty()) {
          batch_jpegs_.pop_back();
          ClearStatus();
          InvalidateRect(capsule_window_, nullptr, FALSE);
        }
        break;
      case CapsuleAction::finish_batch:
        if (batch_jpegs_.empty()) {
          ShowStatus(L"请先截图");
          return;
        }
        Close({std::move(batch_jpegs_), nullptr});
        break;
      case CapsuleAction::cancel_batch:
        Close({});
        break;
      case CapsuleAction::preview_long:
        if (scroll_) OpenPreview(true);
        break;
      case CapsuleAction::join_next:
        ClearStatus();
        JoinNextLongFrame();
        break;
      case CapsuleAction::undo_long:
        if (scroll_ && scroll_->Undo()) {
          ShowStatus(L"已撤销上一屏，当前 " + std::to_wstring(scroll_->frames()) +
                     L" 屏");
        }
        break;
      case CapsuleAction::finish_long:
        FinishLongCapture();
        break;
      case CapsuleAction::cancel_long:
        scroll_.reset();
        long_mode_ = false;
        ClearStatus();
        ResizeCapsule(false);
        InvalidateRect(capsule_window_, nullptr, FALSE);
        break;
      case CapsuleAction::none:
      case CapsuleAction::drag:
        break;
    }
  }

  void CaptureFullScreen() {
    HideCapsuleForCapture();
    Frame frame;
    if (!frame.Read(screen_)) {
      ShowCapsuleAfterCapture();
      ShowStatus(L"无法读取当前屏幕画面");
      return;
    }
    auto jpeg = EncodeSelection(frame.pixels, frame.width,
                                {0, 0, frame.width, frame.height});
    frame.Reset();
    ShowCapsuleAfterCapture();
    if (AddBatchImage(std::move(jpeg))) {
      InvalidateRect(capsule_window_, nullptr, FALSE);
    }
  }

  void StartLongCapture() {
    HideCapsuleForCapture();
    Frame frame;
    if (!frame.Read(screen_)) {
      ShowCapsuleAfterCapture();
      ShowStatus(L"无法读取当前屏幕画面");
      return;
    }
    scroll_ = std::make_unique<ScrollImage>();
    scroll_->Begin(frame, {0, 0, frame.width, frame.height});
    frame.Reset();
    long_mode_ = true;
    status_text_ = L"已截取首屏，滚动后点「接下一屏」";
    ShowCapsuleAfterCapture();
    SetTimer(capsule_window_, kStatusTimer, kStatusDurationMs, nullptr);
  }

  void JoinNextLongFrame() {
    if (!scroll_) return;
    if (scroll_->frames() >= kMaxScrollFrames) {
      ShowStatus(L"已采集满 12 屏，请先完成");
      return;
    }
    HideCapsuleForCapture();
    Frame frame;
    if (!frame.Read(screen_)) {
      ShowCapsuleAfterCapture();
      ShowStatus(L"暂未获取到新画面，请重试");
      return;
    }
    const auto result = scroll_->Append(frame, {0, 0, frame.width, frame.height});
    frame.Reset();
    ShowCapsuleAfterCapture();
    switch (result) {
      case ScrollImage::AppendResult::joined:
        InvalidateRect(capsule_window_, nullptr, FALSE);
        break;
      case ScrollImage::AppendResult::unchanged:
        ShowStatus(L"画面未变化，请向下滚动后重试");
        break;
      case ScrollImage::AppendResult::ambiguous:
        ShowStatus(L"无法可靠拼接，请少滚一点保留重叠");
        break;
      case ScrollImage::AppendResult::limit:
        ShowStatus(L"长截图已达上限，请先完成");
        break;
    }
  }

  void FinishLongCapture() {
    if (!scroll_) return;
    auto jpeg = scroll_->Encode();
    scroll_.reset();
    long_mode_ = false;
    ResizeCapsule(false);
    if (AddBatchImage(std::move(jpeg))) {
      ShowStatus(L"长截图已加入本批");
    } else {
      InvalidateRect(capsule_window_, nullptr, FALSE);
    }
  }

  LRESULT OnCapsuleMessage(UINT message, WPARAM wparam, LPARAM lparam) {
    const POINT point{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    switch (message) {
      case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
      case WM_TIMER:
        if (wparam == kStatusTimer) {
          ClearStatus();
          return 0;
        }
        break;
      case WM_ERASEBKGND:
        return 1;
      case WM_PAINT:
        PaintCapsule();
        return 0;
      case WM_LBUTTONDOWN: {
        pressed_action_ = CapsuleAction::none;
        for (const auto& tool : CapsuleTools()) {
          if (PtInRect(&tool.rect, point)) {
            if (tool.action == CapsuleAction::drag) {
              capsule_dragging_ = true;
              GetCursorPos(&capsule_drag_cursor_);
              capsule_drag_origin_ = capsule_pos_;
              SetCapture(capsule_window_);
              return 0;
            }
            if (tool.enabled) {
              pressed_action_ = tool.action;
              SetCapture(capsule_window_);
            }
            return 0;
          }
        }
        // Empty capsule background can also drag the toolbar.
        capsule_dragging_ = true;
        GetCursorPos(&capsule_drag_cursor_);
        capsule_drag_origin_ = capsule_pos_;
        SetCapture(capsule_window_);
        return 0;
      }
      case WM_MOUSEMOVE:
        if (capsule_dragging_) {
          POINT cursor{};
          GetCursorPos(&cursor);
          const int dx = cursor.x - capsule_drag_cursor_.x;
          const int dy = cursor.y - capsule_drag_cursor_.y;
          capsule_pos_ = {capsule_drag_origin_.x + dx,
                          capsule_drag_origin_.y + dy};
          ResizeCapsule(false);
          return 0;
        }
        break;
      case WM_LBUTTONUP: {
        if (capsule_dragging_) {
          capsule_dragging_ = false;
          if (GetCapture() == capsule_window_) ReleaseCapture();
          ResizeCapsule(true);
          return 0;
        }
        const auto pressed = std::exchange(pressed_action_, CapsuleAction::none);
        if (GetCapture() == capsule_window_) ReleaseCapture();
        if (pressed != CapsuleAction::none) {
          for (const auto& tool : CapsuleTools()) {
            if (tool.action == pressed && PtInRect(&tool.rect, point)) {
              HandleCapsuleAction(pressed);
              break;
            }
          }
        }
        return 0;
      }
      case WM_CAPTURECHANGED:
        capsule_dragging_ = false;
        pressed_action_ = CapsuleAction::none;
        return 0;
      case WM_SETCURSOR: {
        POINT pointer{};
        GetCursorPos(&pointer);
        ScreenToClient(capsule_window_, &pointer);
        for (const auto& tool : CapsuleTools()) {
          if (PtInRect(&tool.rect, pointer)) {
            if (tool.action == CapsuleAction::drag) {
              SetCursor(LoadCursorW(nullptr, IDC_SIZEALL));
              return TRUE;
            }
            if (tool.enabled) {
              SetCursor(LoadCursorW(nullptr, IDC_HAND));
              return TRUE;
            }
          }
        }
        SetCursor(LoadCursorW(nullptr, IDC_ARROW));
        return TRUE;
      }
      case WM_CLOSE:
        Close({});
        return 0;
    }
    return DefWindowProcW(capsule_window_, message, wparam, lparam);
  }

  // ---- Selection Window ----

  void OpenSelection() {
    if (selection_window_) return;
    HideCapsuleForCapture();
    if (!selection_frame_.Read(screen_)) {
      ShowCapsuleAfterCapture();
      ShowStatus(L"无法读取当前屏幕画面");
      return;
    }
    selection_region_ = {};
    selection_drag_ = SelectionDrag::none;
    selection_pressed_ = -1;
    selection_dim_.resize(static_cast<std::size_t>(selection_frame_.width) *
                          selection_frame_.height * 4);
    for (std::size_t i = 0; i < selection_dim_.size(); i += 4) {
      for (std::size_t c = 0; c < 3; ++c) {
        selection_dim_[i + c] =
            static_cast<std::uint8_t>(selection_frame_.pixels[i + c] / 2);
      }
      selection_dim_[i + 3] = 0;
    }
    const auto module = GetModuleHandleW(nullptr);
    selection_window_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
        kSelectionClass,
        L"选区截图",
        WS_POPUP,
        screen_.left, screen_.top, Width(screen_), Height(screen_),
        nullptr, nullptr, module, this);
    if (!selection_window_) {
      DestroySelectionWindow();
      ShowCapsuleAfterCapture();
      ShowStatus(L"无法打开截图选区");
      return;
    }
    ShowWindow(selection_window_, SW_SHOW);
    SetForegroundWindow(selection_window_);
    SetFocus(selection_window_);
    UpdateWindow(selection_window_);
  }

  void DestroySelectionWindow() {
    if (selection_window_) {
      DestroyWindow(selection_window_);
      selection_window_ = nullptr;
    }
    selection_frame_.Reset();
    std::vector<std::uint8_t>().swap(selection_dim_);
  }

  bool ValidSelection() const {
    return Width(selection_region_) >= 2 && Height(selection_region_) >= 2;
  }

  std::vector<SelectionTool> SelectionTools() const {
    const int btn_w = Dp(72);
    const int gap = Dp(6);
    const int total = 2 * btn_w + gap;
    const int start = (selection_frame_.width - total) / 2;
    const int y = Dp(14);
    return {{BoxAt(start, y, btn_w, Dp(34)), SelectionAction::finish, L"完成"},
            {BoxAt(start + btn_w + gap, y, btn_w, Dp(34)),
             SelectionAction::cancel, L"取消"}};
  }

  unsigned int SelectionEdges(POINT point) const {
    const int grip = Dp(7);
    RECT hit = selection_region_;
    InflateRect(&hit, grip, grip);
    if (!PtInRect(&hit, point)) return 0;
    unsigned int edges = 0;
    if (std::abs(point.x - selection_region_.left) <= grip) edges |= left;
    else if (std::abs(point.x - selection_region_.right) <= grip) edges |= right;
    if (std::abs(point.y - selection_region_.top) <= grip) edges |= top;
    else if (std::abs(point.y - selection_region_.bottom) <= grip) edges |= bottom;
    return edges;
  }

  void PaintSelection() {
    PAINTSTRUCT paint{};
    HDC dc = BeginPaint(selection_window_, &paint);
    BITMAPINFO info{};
    auto& header = info.bmiHeader;
    header.biSize = sizeof(header);
    header.biWidth = selection_frame_.width;
    header.biHeight = -selection_frame_.height;
    header.biPlanes = 1;
    header.biBitCount = 32;
    SetDIBitsToDevice(dc, 0, 0, selection_frame_.width, selection_frame_.height,
                      0, 0, 0, selection_frame_.height, selection_dim_.data(),
                      &info, DIB_RGB_COLORS);
    if (ValidSelection()) {
      BitBlt(dc, selection_region_.left, selection_region_.top,
             Width(selection_region_), Height(selection_region_),
             selection_frame_.dc, selection_region_.left, selection_region_.top,
             SRCCOPY);
      HBRUSH green = CreateSolidBrush(kGreen);
      FrameRect(dc, &selection_region_, green);
      const int radius = Dp(4);
      for (LONG x : {selection_region_.left, selection_region_.right - 1}) {
        for (LONG y : {selection_region_.top, selection_region_.bottom - 1}) {
          RECT handle{x - radius, y - radius, x + radius + 1, y + radius + 1};
          FillRect(dc, &handle, green);
          FrameRect(dc, &handle, static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH)));
        }
      }
      DeleteObject(green);
    }

    auto tools = SelectionTools();
    RECT bar{tools.front().rect.left - Dp(6), Dp(8),
             tools.back().rect.right + Dp(6), tools.front().rect.bottom + Dp(6)};
    DrawRoundedRect(dc, bar, Dp(14), CardColor(), true, HairlineColor());
    const auto font = CreateFontW(-Dp(13), 0, 0, 0, FW_MEDIUM, FALSE, FALSE,
                                  FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                                  CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                                  DEFAULT_PITCH, L"Microsoft YaHei UI");
    const auto old_font = font ? SelectObject(dc, font) : nullptr;
    SetBkMode(dc, TRANSPARENT);
    for (auto& tool : tools) {
      const bool primary =
          tool.action == SelectionAction::finish && ValidSelection();
      DrawRoundedRect(dc, tool.rect, Dp(12),
                      primary ? PrimaryColor()
                              : (tool.action == SelectionAction::finish
                                     ? DisabledBgColor()
                                     : SoftColor()));
      SetTextColor(dc, primary ? OnPrimaryColor()
                               : (tool.action == SelectionAction::finish
                                      ? DisabledTextColor()
                                      : PrimaryColor()));
      DrawTextW(dc, tool.label, -1, &tool.rect,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    }
    if (font) {
      SelectObject(dc, old_font);
      DeleteObject(font);
    }
    EndPaint(selection_window_, &paint);
  }

  void CloseSelection(bool confirm) {
    std::vector<std::uint8_t> jpeg;
    if (confirm && ValidSelection()) {
      jpeg = EncodeSelection(selection_frame_.pixels, selection_frame_.width,
                             selection_region_);
    }
    DestroySelectionWindow();
    if (previous_ && IsWindow(previous_) && IsWindowVisible(previous_) &&
        !IsIconic(previous_)) {
      SetForegroundWindow(previous_);
    }
    ShowCapsuleAfterCapture();
    if (confirm) {
      if (AddBatchImage(std::move(jpeg))) {
        InvalidateRect(capsule_window_, nullptr, FALSE);
      }
    }
  }

  LRESULT OnSelectionMessage(UINT message, WPARAM wparam, LPARAM lparam) {
    const POINT point{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    switch (message) {
      case WM_ERASEBKGND:
        return 1;
      case WM_PAINT:
        PaintSelection();
        return 0;
      case WM_LBUTTONDOWN:
        for (const auto& tool : SelectionTools()) {
          if (PtInRect(&tool.rect, point)) {
            selection_pressed_ = static_cast<int>(tool.action);
            SetCapture(selection_window_);
            return 0;
          }
        }
        selection_origin_ = point;
        selection_original_ = selection_region_;
        selection_edges_ = ValidSelection() ? SelectionEdges(point) : 0;
        if (selection_edges_ != 0) selection_drag_ = SelectionDrag::resize;
        else if (ValidSelection() && PtInRect(&selection_region_, point)) {
          selection_drag_ = SelectionDrag::move;
        } else {
          selection_drag_ = SelectionDrag::draw;
          selection_region_ = {point.x, point.y, point.x, point.y};
        }
        SetCapture(selection_window_);
        return 0;
      case WM_MOUSEMOVE:
        if (selection_drag_ != SelectionDrag::none) {
          POINT clamped{std::clamp(point.x, 0L,
                                   static_cast<LONG>(selection_frame_.width)),
                        std::clamp(point.y, 0L,
                                   static_cast<LONG>(selection_frame_.height))};
          RECT before = selection_region_;
          selection_region_ = selection_original_;
          if (selection_drag_ == SelectionDrag::draw) {
            selection_region_ = {std::min(selection_origin_.x, clamped.x),
                                 std::min(selection_origin_.y, clamped.y),
                                 std::max(selection_origin_.x, clamped.x),
                                 std::max(selection_origin_.y, clamped.y)};
          } else if (selection_drag_ == SelectionDrag::move) {
            OffsetRect(&selection_region_,
                       std::clamp(clamped.x - selection_origin_.x,
                                  -selection_region_.left,
                                  selection_frame_.width - selection_region_.right),
                       std::clamp(clamped.y - selection_origin_.y,
                                  -selection_region_.top,
                                  selection_frame_.height - selection_region_.bottom));
          } else {
            if (selection_edges_ & left) {
              selection_region_.left =
                  std::min(clamped.x, selection_region_.right - 2);
            }
            if (selection_edges_ & right) {
              selection_region_.right =
                  std::max(clamped.x, selection_region_.left + 2);
            }
            if (selection_edges_ & top) {
              selection_region_.top =
                  std::min(clamped.y, selection_region_.bottom - 2);
            }
            if (selection_edges_ & bottom) {
              selection_region_.bottom =
                  std::max(clamped.y, selection_region_.top + 2);
            }
          }
          RECT dirty{};
          UnionRect(&dirty, &before, &selection_region_);
          InflateRect(&dirty, Dp(6), Dp(6));
          dirty.top = 0;
          dirty.left = 0;
          dirty.right = selection_frame_.width;
          dirty.bottom = std::max(dirty.bottom, static_cast<LONG>(Dp(56)));
          InvalidateRect(selection_window_, &dirty, FALSE);
        }
        return 0;
      case WM_LBUTTONUP: {
        const auto pressed = std::exchange(selection_pressed_, -1);
        selection_drag_ = SelectionDrag::none;
        if (GetCapture() == selection_window_) ReleaseCapture();
        for (const auto& tool : SelectionTools()) {
          if (pressed == static_cast<int>(tool.action) &&
              PtInRect(&tool.rect, point)) {
            if (tool.action == SelectionAction::cancel) {
              CloseSelection(false);
            } else if (ValidSelection()) {
              CloseSelection(true);
            }
            return 0;
          }
        }
        return 0;
      }
      case WM_CAPTURECHANGED:
        selection_drag_ = SelectionDrag::none;
        selection_pressed_ = -1;
        return 0;
      case WM_SETCURSOR: {
        POINT pointer{};
        GetCursorPos(&pointer);
        ScreenToClient(selection_window_, &pointer);
        for (const auto& tool : SelectionTools()) {
          if (PtInRect(&tool.rect, pointer)) {
            SetCursor(LoadCursorW(nullptr, IDC_HAND));
            return TRUE;
          }
        }
        auto cursor = IDC_CROSS;
        if (ValidSelection()) {
          const auto edges = SelectionEdges(pointer);
          if (edges == (left | top) || edges == (right | bottom)) {
            cursor = IDC_SIZENWSE;
          } else if (edges == (right | top) || edges == (left | bottom)) {
            cursor = IDC_SIZENESW;
          } else if (edges & (left | right)) {
            cursor = IDC_SIZEWE;
          } else if (edges & (top | bottom)) {
            cursor = IDC_SIZENS;
          } else if (PtInRect(&selection_region_, pointer)) {
            cursor = IDC_SIZEALL;
          }
        }
        SetCursor(LoadCursorW(nullptr, cursor));
        return TRUE;
      }
      case WM_KEYDOWN:
        if (wparam == VK_RETURN && ValidSelection()) {
          CloseSelection(true);
          return 0;
        }
        if (wparam == VK_ESCAPE) {
          CloseSelection(false);
          return 0;
        }
        break;
      case WM_RBUTTONUP:
      case WM_CLOSE:
      case WM_DISPLAYCHANGE:
      case WM_DPICHANGED:
        CloseSelection(false);
        return 0;
    }
    return DefWindowProcW(selection_window_, message, wparam, lparam);
  }

  // ---- Preview Window ----

  void OpenPreview(bool long_readonly) {
    if (preview_window_) return;
    preview_readonly_ = long_readonly;
    if (long_readonly) {
      preview_temp_ = scroll_ ? scroll_->Encode() : std::vector<std::uint8_t>{};
      if (preview_temp_.empty()) {
        ShowStatus(L"暂无可预览的长截图");
        return;
      }
      preview_index_ = 0;
    } else {
      if (batch_jpegs_.empty()) return;
      preview_index_ = std::clamp(preview_index_, 0,
                                  static_cast<int>(batch_jpegs_.size()) - 1);
    }
    if (capsule_window_) ShowWindow(capsule_window_, SW_HIDE);
    const int w = std::min(Dp(780), Width(work_) - Dp(48));
    const int h = std::min(Dp(560), Height(work_) - Dp(48));
    const int x = work_.left + (Width(work_) - w) / 2;
    const int y = work_.top + (Height(work_) - h) / 2;
    const auto module = GetModuleHandleW(nullptr);
    preview_window_ = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
        kPreviewClass,
        L"截图预览",
        WS_POPUP,
        x, y, w, h,
        nullptr, nullptr, module, this);
    if (!preview_window_) {
      DestroyPreviewWindow();
      ShowCapsuleAfterCapture();
      return;
    }
    ShowWindow(preview_window_, SW_SHOW);
    SetForegroundWindow(preview_window_);
    SetFocus(preview_window_);
    UpdateWindow(preview_window_);
  }

  void DestroyPreviewWindow() {
    if (preview_window_) {
      DestroyWindow(preview_window_);
      preview_window_ = nullptr;
    }
    preview_temp_.clear();
  }

  void ClosePreview() {
    DestroyPreviewWindow();
    if (previous_ && IsWindow(previous_) && IsWindowVisible(previous_) &&
        !IsIconic(previous_)) {
      SetForegroundWindow(previous_);
    }
    ShowCapsuleAfterCapture();
  }

  std::vector<PreviewTool> PreviewTools(int width) const {
    const int btn_w = Dp(64);
    const int gap = Dp(6);
    const int h = Dp(32);
    const int y = Dp(10);
    std::vector<PreviewTool> tools;
    int right = width - Dp(12);
    tools.push_back({BoxAt(right - btn_w, y, btn_w, h), PreviewAction::close,
                     L"返回", true});
    right -= btn_w + gap;
    if (!preview_readonly_) {
      tools.push_back({BoxAt(right - btn_w, y, btn_w, h), PreviewAction::remove,
                       L"删除", !batch_jpegs_.empty()});
      right -= btn_w + gap;
      const bool many = batch_jpegs_.size() > 1;
      if (many) {
        tools.push_back(
            {BoxAt(right - btn_w, y, btn_w, h), PreviewAction::move_right,
             L"后移",
             preview_index_ + 1 < static_cast<int>(batch_jpegs_.size())});
        right -= btn_w + gap;
        tools.push_back(
            {BoxAt(right - btn_w, y, btn_w, h), PreviewAction::move_left,
             L"前移", preview_index_ > 0});
        right -= btn_w + gap;
      }
      tools.push_back({BoxAt(right - btn_w, y, btn_w, h), PreviewAction::next,
                       L"下一张",
                       many &&
                           preview_index_ + 1 <
                               static_cast<int>(batch_jpegs_.size())});
      right -= btn_w + gap;
      tools.push_back({BoxAt(right - btn_w, y, btn_w, h), PreviewAction::prev,
                       L"上一张", many && preview_index_ > 0});
    }
    return tools;
  }

  void PaintPreview() {
    PAINTSTRUCT paint{};
    HDC dc = BeginPaint(preview_window_, &paint);
    RECT client{};
    GetClientRect(preview_window_, &client);
    HBRUSH bg = CreateSolidBrush(kBlack);
    FillRect(dc, &client, bg);
    DeleteObject(bg);

    const int bar_h = Dp(52);
    auto tools = PreviewTools(Width(client));
    const auto font = CreateFontW(-Dp(13), 0, 0, 0, FW_MEDIUM, FALSE, FALSE,
                                  FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                                  CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
                                  DEFAULT_PITCH, L"Microsoft YaHei UI");
    const auto old_font = font ? SelectObject(dc, font) : nullptr;
    SetBkMode(dc, TRANSPARENT);
    const std::wstring title = preview_readonly_
        ? L"长截图预览 · " + std::to_wstring(scroll_ ? scroll_->frames() : 1) +
              L" 屏"
        : L"第 " + std::to_wstring(preview_index_ + 1) + L" / " +
              std::to_wstring(batch_jpegs_.size()) + L" 张";
    RECT title_rect{Dp(14), 0, Dp(260), bar_h};
    SetTextColor(dc, kWhite);
    DrawTextW(dc, title.c_str(), -1, &title_rect,
              DT_LEFT | DT_VCENTER | DT_SINGLELINE);
    for (auto& tool : tools) {
      DrawRoundedRect(dc, tool.rect, Dp(10),
                      tool.enabled ? kGreen : RGB(56, 60, 57));
      SetTextColor(dc, tool.enabled ? kWhite : RGB(150, 155, 152));
      DrawTextW(dc, tool.label, -1, &tool.rect,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    }
    if (font) {
      SelectObject(dc, old_font);
      DeleteObject(font);
    }

    const auto& bytes = preview_readonly_ ? preview_temp_
                                          : batch_jpegs_[preview_index_];
    if (!bytes.empty()) {
      GdiplusScope gdiplus;
      if (gdiplus.ok()) {
        HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE, bytes.size());
        if (mem) {
          void* ptr = GlobalLock(mem);
          if (ptr) {
            std::copy(bytes.begin(), bytes.end(),
                      static_cast<std::uint8_t*>(ptr));
            GlobalUnlock(mem);
            IStream* stream = nullptr;
            if (SUCCEEDED(CreateStreamOnHGlobal(mem, TRUE, &stream))) {
              Gdiplus::Bitmap bitmap(stream);
              if (bitmap.GetLastStatus() == Gdiplus::Ok &&
                  bitmap.GetWidth() > 0 && bitmap.GetHeight() > 0) {
                const int area_w = std::max(1, Width(client) - Dp(24));
                const int area_h =
                    std::max(1, Height(client) - bar_h - Dp(16));
                const double ratio = std::min(
                    static_cast<double>(area_w) / bitmap.GetWidth(),
                    static_cast<double>(area_h) / bitmap.GetHeight());
                const int draw_w =
                    std::max(1, static_cast<int>(bitmap.GetWidth() * ratio));
                const int draw_h =
                    std::max(1, static_cast<int>(bitmap.GetHeight() * ratio));
                const int draw_x = (Width(client) - draw_w) / 2;
                const int draw_y = bar_h + (area_h - draw_h) / 2;
                Gdiplus::Graphics graphics(dc);
                graphics.SetInterpolationMode(
                    Gdiplus::InterpolationModeHighQualityBicubic);
                graphics.DrawImage(&bitmap, draw_x, draw_y, draw_w, draw_h);
              }
              stream->Release();
            } else {
              GlobalFree(mem);
            }
          } else {
            GlobalFree(mem);
          }
        }
      }
    }
    EndPaint(preview_window_, &paint);
  }

  void HandlePreviewAction(PreviewAction action) {
    switch (action) {
      case PreviewAction::prev:
        if (!preview_readonly_ && preview_index_ > 0) {
          --preview_index_;
          InvalidateRect(preview_window_, nullptr, FALSE);
        }
        break;
      case PreviewAction::next:
        if (!preview_readonly_ &&
            preview_index_ + 1 < static_cast<int>(batch_jpegs_.size())) {
          ++preview_index_;
          InvalidateRect(preview_window_, nullptr, FALSE);
        }
        break;
      case PreviewAction::move_left:
        if (!preview_readonly_ && preview_index_ > 0) {
          std::swap(batch_jpegs_[preview_index_],
                    batch_jpegs_[preview_index_ - 1]);
          --preview_index_;
          InvalidateRect(preview_window_, nullptr, FALSE);
        }
        break;
      case PreviewAction::move_right:
        if (!preview_readonly_ &&
            preview_index_ + 1 < static_cast<int>(batch_jpegs_.size())) {
          std::swap(batch_jpegs_[preview_index_],
                    batch_jpegs_[preview_index_ + 1]);
          ++preview_index_;
          InvalidateRect(preview_window_, nullptr, FALSE);
        }
        break;
      case PreviewAction::remove:
        if (!preview_readonly_ && !batch_jpegs_.empty()) {
          batch_jpegs_.erase(batch_jpegs_.begin() + preview_index_);
          if (batch_jpegs_.empty()) {
            ClosePreview();
          } else {
            preview_index_ = std::min(
                preview_index_, static_cast<int>(batch_jpegs_.size()) - 1);
            InvalidateRect(preview_window_, nullptr, FALSE);
          }
        }
        break;
      case PreviewAction::close:
        ClosePreview();
        break;
    }
  }

  LRESULT OnPreviewMessage(UINT message, WPARAM wparam, LPARAM lparam) {
    const POINT point{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    switch (message) {
      case WM_ERASEBKGND:
        return 1;
      case WM_PAINT:
        PaintPreview();
        return 0;
      case WM_LBUTTONUP: {
        RECT client{};
        GetClientRect(preview_window_, &client);
        for (const auto& tool : PreviewTools(Width(client))) {
          if (tool.enabled && PtInRect(&tool.rect, point)) {
            HandlePreviewAction(tool.action);
            return 0;
          }
        }
        return 0;
      }
      case WM_SETCURSOR: {
        RECT client{};
        GetClientRect(preview_window_, &client);
        POINT pointer{};
        GetCursorPos(&pointer);
        ScreenToClient(preview_window_, &pointer);
        for (const auto& tool : PreviewTools(Width(client))) {
          if (tool.enabled && PtInRect(&tool.rect, pointer)) {
            SetCursor(LoadCursorW(nullptr, IDC_HAND));
            return TRUE;
          }
        }
        SetCursor(LoadCursorW(nullptr, IDC_ARROW));
        return TRUE;
      }
      case WM_KEYDOWN:
        if (wparam == VK_ESCAPE) {
          ClosePreview();
          return 0;
        }
        if (wparam == VK_LEFT) {
          HandlePreviewAction(PreviewAction::prev);
          return 0;
        }
        if (wparam == VK_RIGHT) {
          HandlePreviewAction(PreviewAction::next);
          return 0;
        }
        if (wparam == VK_DELETE && !preview_readonly_) {
          HandlePreviewAction(PreviewAction::remove);
          return 0;
        }
        break;
      case WM_CLOSE:
        ClosePreview();
        return 0;
    }
    return DefWindowProcW(preview_window_, message, wparam, lparam);
  }

  // ---- Window Procedures ----

  static LRESULT CALLBACK CapsuleProc(HWND hwnd,
                                      UINT message,
                                      WPARAM wparam,
                                      LPARAM lparam) {
    if (message == WM_NCCREATE) {
      auto* self = static_cast<Session*>(
          reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
      self->capsule_window_ = hwnd;
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    auto* self =
        reinterpret_cast<Session*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (!self || message == WM_DESTROY || message == WM_NCDESTROY) {
      return DefWindowProcW(hwnd, message, wparam, lparam);
    }
    return self->OnCapsuleMessage(message, wparam, lparam);
  }

  static LRESULT CALLBACK SelectionProc(HWND hwnd,
                                        UINT message,
                                        WPARAM wparam,
                                        LPARAM lparam) {
    if (message == WM_NCCREATE) {
      auto* self = static_cast<Session*>(
          reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
      self->selection_window_ = hwnd;
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    auto* self =
        reinterpret_cast<Session*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (!self || message == WM_DESTROY || message == WM_NCDESTROY) {
      return DefWindowProcW(hwnd, message, wparam, lparam);
    }
    return self->OnSelectionMessage(message, wparam, lparam);
  }

  static LRESULT CALLBACK PreviewProc(HWND hwnd,
                                      UINT message,
                                      WPARAM wparam,
                                      LPARAM lparam) {
    if (message == WM_NCCREATE) {
      auto* self = static_cast<Session*>(
          reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
      self->preview_window_ = hwnd;
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    auto* self =
        reinterpret_cast<Session*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (!self || message == WM_DESTROY || message == WM_NCDESTROY) {
      return DefWindowProcW(hwnd, message, wparam, lparam);
    }
    return self->OnPreviewMessage(message, wparam, lparam);
  }

  HWND previous_ = nullptr;
  HWND capsule_window_ = nullptr;
  HWND selection_window_ = nullptr;
  HWND preview_window_ = nullptr;
  Completion completion_;
  RECT screen_{};
  RECT work_{};
  double scale_ = 1.0;
  int max_images_ = 12;
  std::size_t max_total_bytes_ = 24 * 1024 * 1024;

  // Capsule state
  POINT capsule_pos_{};
  POINT capsule_drag_cursor_{};
  POINT capsule_drag_origin_{};
  bool capsule_dragging_ = false;
  CapsuleAction pressed_action_ = CapsuleAction::none;
  bool long_mode_ = false;
  std::wstring status_text_;

  // Batch & scroll state
  std::vector<std::vector<std::uint8_t>> batch_jpegs_;
  std::unique_ptr<ScrollImage> scroll_;

  // Selection state
  Frame selection_frame_;
  std::vector<std::uint8_t> selection_dim_;
  RECT selection_region_{};
  RECT selection_original_{};
  POINT selection_origin_{};
  SelectionDrag selection_drag_ = SelectionDrag::none;
  unsigned int selection_edges_ = 0;
  int selection_pressed_ = -1;

  // Preview state
  bool preview_readonly_ = false;
  int preview_index_ = 0;
  bool dark_mode_ = false;
  std::vector<std::uint8_t> preview_temp_;
  RECT anchor_ball_{};
};

WindowsScreenCapture::WindowsScreenCapture() = default;
WindowsScreenCapture::~WindowsScreenCapture() = default;

void WindowsScreenCapture::Start(HMONITOR monitor,
                                 HWND previous_window,
                                 RECT anchor_ball,
                                 int max_images,
                                 std::size_t max_total_bytes,
                                 Completion completion,
                                 bool dark_mode) {
  if (session_ && session_->active()) {
    completion({{}, "已有截图正在进行"});
    return;
  }
  session_ = std::make_unique<Session>();
  session_->Start(monitor, previous_window, anchor_ball, max_images,
                  max_total_bytes, std::move(completion), dark_mode);
}

void WindowsScreenCapture::Cancel() {
  if (session_) session_->Close({});
}
