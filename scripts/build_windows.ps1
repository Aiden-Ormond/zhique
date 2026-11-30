# 智阅 Windows 构建脚本（在 Windows 开发机或 CI 上执行）
$ErrorActionPreference = "Stop"
Push-Location "$PSScriptRoot/../app"
flutter create --platforms=windows --project-name zhique --org com.zhique .
if ($LASTEXITCODE -ne 0) { throw "flutter create 失败" }
flutter pub get
if ($LASTEXITCODE -ne 0) { throw "flutter pub get 失败" }
flutter build windows --release
if ($LASTEXITCODE -ne 0) { throw "flutter build windows 失败" }
$release = "build/windows/x64/runner/Release"
New-Item -ItemType Directory -Force -Path "../dist" | Out-Null
Copy-Item "$release/智阅.exe" "../dist/智阅-Windows.exe" -Force
Pop-Location

Push-Location "$PSScriptRoot/.."
$iscc = "C:\Program Files (x86)\Inno Setup 6\ISCC.exe"
if (Test-Path $iscc) {
  & $iscc "installer\zhique.iss" /DAppVersion=1.0.0 /DSourceExe=..\app\build\windows\x64\runner\Release
} else {
  Write-Warning "未安装 Inno Setup 6，跳过安装包生成"
}
Pop-Location
