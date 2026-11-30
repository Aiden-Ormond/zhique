#include "win32_window.h"

#include <flutter_windows.h>
#include <windowsx.h>

#include "resource.h"

namespace {

constexpr const wchar_t* kWindowClassName = L"FLUTTER_RUNNER_WIN32_WINDOW";

// 按 DPI 缩放逻辑尺寸。
UINT ScaleForDpi(UINT value, UINT dpi) {
  return static_cast<UINT>(value * dpi / 96.0);
}

}  // namespace

Win32Window::Win32Window() {
  ::SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
}

Win32Window::~Win32Window() { Destroy(); }

bool Win32Window::Create(const std::wstring& title, const Point& origin, const Size& size) {
  Destroy();

  WNDCLASS window_class{};
  window_class.hCursor = ::LoadCursor(nullptr, IDC_ARROW);
  window_class.lpszClassName = kWindowClassName;
  window_class.style = CS_HREDRAW | CS_VREDRAW;
  window_class.cbClsExtra = 0;
  window_class.cbWndExtra = 0;
  window_class.hInstance = ::GetModuleHandle(nullptr);
  window_class.hIcon = ::LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
  window_class.hbrBackground = 0;
  window_class.lpszMenuName = nullptr;
  window_class.lpfnWndProc = WndProc;

  if (!::RegisterClass(&window_class) && ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }

  const UINT dpi = ::GetDpiForSystem();
  HWND window = ::CreateWindow(
      kWindowClassName, title.c_str(), WS_OVERLAPPEDWINDOW,
      static_cast<int>(ScaleForDpi(origin.x, dpi)), static_cast<int>(ScaleForDpi(origin.y, dpi)),
      static_cast<int>(ScaleForDpi(size.width, dpi)), static_cast<int>(ScaleForDpi(size.height, dpi)),
      nullptr, nullptr, window_class.hInstance, this);
  if (window == nullptr) {
    return false;
  }

  ::ShowWindow(window, SW_SHOW);
  ::UpdateWindow(window);
  return true;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) { quit_on_close_ = quit_on_close; }

RECT Win32Window::GetClientArea() {
  RECT frame{};
  ::GetClientRect(window_handle_, &frame);
  return frame;
}

void Win32Window::Show() { ::ShowWindow(window_handle_, SW_SHOWNORMAL); }

bool Win32Window::OnCreate() { return true; }

void Win32Window::OnDestroy() {}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  ::SetParent(child_content_, window_handle_);
  ResizeChild();
}

void Win32Window::ResizeChild() {
  if (child_content_ == nullptr) return;
  RECT frame = GetClientArea();
  ::MoveWindow(child_content_, 0, 0, frame.right - frame.left, frame.bottom - frame.top, TRUE);
}

LRESULT Win32Window::MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                                    LPARAM const lparam) noexcept {
  switch (message) {
    case WM_DESTROY:
      window_handle_ = nullptr;
      child_content_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        ::PostQuitMessage(0);
      }
      return 0;
    case WM_SIZE:
      ResizeChild();
      return 0;
    case WM_DPICHANGED: {
      auto new_rect = reinterpret_cast<RECT*>(lparam);
      ::SetWindowPos(window, nullptr, new_rect->left, new_rect->top,
                     new_rect->right - new_rect->left, new_rect->bottom - new_rect->top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }
    default:
      return ::DefWindowProc(window, message, wparam, lparam);
  }
}

void Win32Window::Destroy() {
  if (window_handle_) {
    ::DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(::GetWindowLongPtr(window, GWLP_USERDATA));
}

LRESULT CALLBACK Win32Window::WndProc(HWND const window, UINT const message,
                                      WPARAM const wparam, LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));
    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }
  return ::DefWindowProc(window, message, wparam, lparam);
}
