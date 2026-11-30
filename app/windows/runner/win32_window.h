#ifndef RUNNER_WIN32_WINDOW_H_
#define RUNNER_WIN32_WINDOW_H_

#include <windows.h>

#include <string>

// 一个可承载 Flutter 视图的 Win32 窗口。
class Win32Window {
 public:
  struct Point {
    unsigned int x;
    unsigned int y;
    Point(unsigned int x, unsigned int y) : x(x), y(y) {}
  };

  struct Size {
    unsigned int width;
    unsigned int height;
    Size(unsigned int width, unsigned int height) : width(width), height(height) {}
  };

  Win32Window();
  virtual ~Win32Window();

  // 创建窗口。返回 false 表示创建失败。
  bool Create(const std::wstring& title, const Point& origin, const Size& size);

  // 关闭窗口时是否退出消息循环。
  void SetQuitOnClose(bool quit_on_close);

  // 客户区坐标（物理像素）。
  RECT GetClientArea();

  // 显示窗口。
  void Show();

  HWND GetHandle() { return window_handle_; }

 protected:
  virtual bool OnCreate();
  virtual void OnDestroy();
  virtual LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                                 LPARAM const lparam) noexcept;

  // 把 Flutter 视图嵌入窗口。
  void SetChildContent(HWND content);

  // 窗口尺寸变化时重新布局子视图。
  void ResizeChild();

 private:
  static constexpr const wchar_t* kWindowClassName = L"FLUTTER_RUNNER_WIN32_WINDOW";

  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) noexcept;

  void Destroy();

  HWND window_handle_ = nullptr;
  HWND child_content_ = nullptr;
  bool quit_on_close_ = false;

  static Win32Window* GetThisFromHandle(HWND const window) noexcept;
};

#endif  // RUNNER_WIN32_WINDOW_H_
