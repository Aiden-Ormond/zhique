#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE *unused;
    if (freopen_s(&unused, "CONOUT$", "w", stdout)) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr)) {
      _dup2(_fileno(stdout), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

std::vector<std::string> GetCommandLineArguments() {
  int argc;
  wchar_t **argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::vector<std::string>();
  }

  std::vector<std::string> command_line_arguments;
  for (int i = 1; i < argc; i++) {
    std::wstring arg(argv[i]);
    int size_needed = ::WideCharToMultiByte(CP_UTF8, 0, arg.c_str(), (int)arg.size(),
                                            nullptr, 0, nullptr, nullptr);
    std::string utf8(size_needed, 0);
    ::WideCharToMultiByte(CP_UTF8, 0, arg.c_str(), (int)arg.size(), &utf8[0], size_needed,
                          nullptr, nullptr);
    command_line_arguments.push_back(utf8);
  }

  ::LocalFree(argv);
  return command_line_arguments;
}
