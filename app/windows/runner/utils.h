#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <string>
#include <vector>

// 创建调试控制台。
void CreateAndAttachConsole();

// 获取命令行参数（UTF-8）。
std::vector<std::string> GetCommandLineArguments();

#endif  // RUNNER_UTILS_H_
