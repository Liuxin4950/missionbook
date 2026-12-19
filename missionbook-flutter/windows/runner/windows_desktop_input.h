#ifndef RUNNER_WINDOWS_DESKTOP_INPUT_H_
#define RUNNER_WINDOWS_DESKTOP_INPUT_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <ole2.h>
#include <windows.h>

#include <memory>
#include <string>
#include <vector>

class WindowsDesktopInput {
 public:
  WindowsDesktopInput(HWND view_hwnd, HWND top_hwnd,
                      flutter::BinaryMessenger* messenger);
  ~WindowsDesktopInput();

  WindowsDesktopInput(const WindowsDesktopInput&) = delete;
  WindowsDesktopInput& operator=(const WindowsDesktopInput&) = delete;

 private:
  class DropTarget;

  void HandleDragEnter(IDataObject* data, DWORD key_state, POINTL pt,
                       DWORD* effect);
  void HandleDragOver(DWORD key_state, POINTL pt, DWORD* effect);
  void HandleDragLeave();
  void HandleDrop(IDataObject* data, DWORD key_state, POINTL pt, DWORD* effect);

  void EmitDragEvent(const std::string& method, POINTL pt, DWORD key_state,
                     bool has_files, bool has_text,
                     const std::vector<std::string>* paths = nullptr,
                     const std::string* text = nullptr);
  flutter::EncodableValue ReadClipboard() const;
  std::pair<double, double> ToLogicalClientPoint(POINTL screen_pt) const;

  HWND view_hwnd_ = nullptr;
  HWND registered_hwnd_ = nullptr;
  bool drag_has_files_ = false;
  bool drag_has_text_ = false;
  DropTarget* drop_target_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_WINDOWS_DESKTOP_INPUT_H_
