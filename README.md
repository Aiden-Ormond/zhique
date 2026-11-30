# 智阅 · 智能 AI 阅卷系统

> 面向教师的专业级 AI 阅卷工具：上传试卷、标准答案、评分细则与学生答题卡，AI 先独立解题、
> 再比对教师答案、按评分细则逐点计分，实时显示真实进度与剩余时间，最后一键导出可自定义字段的 XLSX 成绩表。

- 支持平台：**Windows 10 / 11**（Flutter 桌面）、**Android 8.0+**（Flutter）
- 技术栈：Flutter 3 + Dart 3，核心业务为纯 Dart 包 `packages/zhique_core`，两平台共享
- 品牌图标：正式图标 `logo.png`（品牌蓝 `#4285F4`），已生成多尺寸 ICO 与 Android 自适应图标

## 目录结构

```
zhique/
├── app/                        Flutter 应用（Windows + Android 共用 lib/）
│   ├── lib/
│   │   ├── main.dart           入口、主题、Windows/Android 双外壳
│   │   ├── data/database.dart  SQLite（事务、成绩、任务、日志、附件）
│   │   ├── services/           API Key 安全存储、试卷导入、通知、Excel 导出
│   │   ├── state/app_state.dart 全局状态与任务编排
│   │   └── ui/                 工作台、任务、复核、导出、模型、设置
│   ├── android/                清单、Gradle、自适应图标、启动页
│   ├── windows/                Win32 runner、CMake、Runner.rc（多尺寸 ICO、版本信息）
│   └── assets/images/logo.png  正式品牌图标
├── packages/zhique_core/       纯 Dart 核心引擎（可独立测试）
│   ├── lib/src/ai/             供应商适配（OpenAI/Gemini/Claude/DeepSeek/通义/智谱）
│   ├── lib/src/grading/        规范化、评分细则引擎、答案比对、复核策略、阅卷流水线
│   ├── lib/src/tasks/          进度、ETA 估算、任务执行器（暂停/恢复/断点续跑）
│   ├── lib/src/export/         XLSX 生成器、导出字段配置与模板
│   ├── lib/src/stats/          成绩统计与排名规则
│   └── test/                   59 个真实单元测试
├── installer/zhique.iss        Inno Setup 安装脚本（含图标、快捷方式、卸载）
├── .github/workflows/build.yml CI：Windows EXE/安装包 + Android APK
└── scripts/                    本地构建脚本
```

## 已实现的关键行为

**AI 独立解题**：`solvePaper()` 的接口不接收教师答案，从代码层面保证“先独立解题后读答案”；
解题结果（答案、步骤、公式、知识点、置信度）先落库，再进入比对与评分。

**评分细则引擎**：模型只能对教师给定评分点返回 `full/partial/none`，分数由程序按
`评分点分值 × 命中比例` 计算，支持必要条件封顶、错误知识点扣分上限、0.5 分步长取整；
模型虚构的评分点会被丢弃；缺少细则时只产生“建议分 + 待复核”，不冒充正式标准。

**语义与等价判定**：全半角/标点/虚词规范化、同义术语词典、分数与小数/百分数等价、
选择题选项集合、单位识别、否定词保护；最终语义由模型判定，本地规则做交叉校验，
两者冲突时降低置信度并强制人工复核。

**联网搜索与思考强度的能力边界**：每个供应商有独立映射（Gemini `google_search`、
Anthropic `web_search_20250305`、通义 `enable_search`、智谱 `web_search` 工具、
OpenAI `web_search_preview`；思考强度映射 `reasoning_effort` / `thinking.budget_tokens` /
`thinkingConfig.thinkingBudget` / `enable_thinking` / `thinking.type`）。
模型不支持时直接抛 `unsupported` 并在界面提示，**不会假装开启成功**，也不会发出请求。

**任务可靠性**：单题失败不中断整卷，单份答题卡失败不中断全班；每份结果即时事务落库，
重跑时自动跳过已完成学生（不重复消耗 API 费用）；暂停/恢复/取消均可用。

**真实进度与剩余时间**：进度 = 已完成工作单元 / 总工作单元；ETA 用按阶段加权的滑动平均
（识别、评分、复核分别统计），样本不足显示“正在估算剩余时间……”，波动大（CV > 0.35）
显示区间而非虚假精确倒计时。

**XLSX 导出**：自研 OOXML 生成器（无第三方 Excel 依赖），支持多工作表、表头样式、
冻结表头、自动筛选、列宽、真实数值与数字格式（0.0 / 0.00 / 0.00%）、UTF-8 中文 inline 字符串；
导出中心支持字段勾选、排序、改名、工作表/文件名、统计表开关、预览、模板保存。

## 构建

### 环境要求

- Flutter 3.24+（Windows 需 Visual Studio 2022 "Desktop development with C++"；Android 需 JDK 17 + Android SDK 35）
- 本仓库已在 CI（`.github/workflows/build.yml`）中配置好两端构建

### Windows

```powershell
cd app
flutter create --platforms=windows --project-name zhique --org com.zhique .
flutter pub get
flutter build windows --release
# 产物：app/build/windows/x64/runner/Release/智阅.exe（含 data/、flutter_windows.dll）
# 安装包：
& "C:\Program Files (x86)\Inno Setup 6\ISCC.exe" installer\zhique.iss
```

图标链路：`assets/images/logo.png` → `tools/gen_icons.py` → `windows/runner/resources/app_icon.ico`
（10 个尺寸）→ `Runner.rc` 资源 + `main.cpp`/`win32_window.cpp` 的 `LoadIcon(IDI_APP_ICON)`
→ EXE 图标、任务栏/标题栏图标、安装包图标、快捷方式图标。

### Android

```bash
cd app
flutter create --platforms=android --project-name zhique --org com.zhique .
flutter pub get
flutter build apk --release
# 产物：app/build/app/outputs/flutter-apk/app-release.apk
```

发布签名（正式包）：

```bash
flutter build apk --release \
  -PZHIQUE_KEYSTORE=/path/to/zhique.jks \
  -PZHIQUE_STORE_PASSWORD=*** -PZHIQUE_KEY_ALIAS=zhique -PZHIQUE_KEY_PASSWORD=***
```

图标链路：`logo.png` → `mipmap-*/ic_launcher.png`（48/72/96/144/192）
+ `mipmap-anydpi-v26/ic_launcher.xml` 自适应图标（白底 + 品牌前景）+ `launch_background.xml` 启动页。

### 核心引擎测试

```bash
cd packages/zhique_core
dart pub get
dart analyze
dart test --reporter expanded
```

## 支持的 AI 服务商

| 服务商 | 协议 | 图片输入 | 原生联网 | 思考强度映射 |
| --- | --- | --- | --- | --- |
| OpenAI | chat/completions | 部分模型 | `web_search_preview` | `reasoning_effort` |
| Google Gemini | generateContent | 是 | `google_search` | `thinkingConfig.thinkingBudget` |
| Anthropic Claude | messages | 是 | `web_search_20250305` | `thinking.budget_tokens` |
| DeepSeek | chat/completions | 否（需另配视觉模型） | 不支持 | 切换到推理模型 |
| 阿里云通义千问 | compatible-mode | 部分模型 | `enable_search` | `enable_thinking` + `thinking_budget` |
| 智谱 AI | paas/v4 | 部分模型 | `web_search` 工具 | `thinking.type` |
| 自定义兼容服务 | chat/completions | 手动声明 | 手动声明 | 手动声明 |

能力值可在“AI 模型 → 编辑”中按实际订阅覆盖；声明与实际不符时，请求会被供应商拒绝并显示原始错误。

## 数据与安全

- API Key 存于 `flutter_secure_storage`（Android Keystore / Windows 凭据保护），不写数据库、日志、备份。
- 成绩写入使用 SQLite 事务；人工改分同时写入 `review_records`（原分、新分、时间、原因、操作人）。
- 上传前提示：学生答题卡与试卷内容会发送到所选第三方模型服务。
- 日志经 `LogRedactor` 脱敏（sk-*/AIza*/长十六进制串），不含学生答案正文。

## 已知限制

详见交付目录 `reports/已知问题.txt`。要点：

- 本仓库在 Android 设备上的 Linux 容器内开发，**没有 Windows/MSVC 工具链，也没有 arm64 版 Flutter SDK**，
  因此 EXE/APK 需在 CI 或本地开发机生成；本环境未产出二进制。
- 扫描版 PDF 需先转为图片（应用内无 PDF 光栅化依赖）。
- Android 后台继续阅卷需要前台服务插件；当前实现为“应用在前台运行 + 进度通知”，
  系统回收进程后任务会停在已持久化的进度，重新打开应用可继续（不会重复计费）。
