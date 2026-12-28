#ifndef RUNNER_WINDOWS_SCREEN_CAPTURE_H_
#define RUNNER_WINDOWS_SCREEN_CAPTURE_H_

#include <windows.h>

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <vector>

struct WindowsScreenCaptureResult {
  std::vector<std::vector<std::uint8_t>> jpegs;
  const char* error = nullptr;
};

// Owns the floating continuous capture capsule, selection window, preview
// window, and manual scroll-stitching session for one overlay capture request.
class WindowsScreenCapture {
 public:
  using Completion = std::function<void(WindowsScreenCaptureResult)>;

  WindowsScreenCapture();
  ~WindowsScreenCapture();
  void Start(HMONITOR monitor,
             HWND previous_window,
             RECT anchor_ball,
             int max_images,
             std::size_t max_total_bytes,
             Completion completion,
             bool dark_mode = false);
  void Cancel();

 private:
  class Session;
  std::unique_ptr<Session> session_;
};

#endif  // RUNNER_WINDOWS_SCREEN_CAPTURE_H_
