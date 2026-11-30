#!/usr/bin/env bash
# 智阅 Android 构建脚本
set -euo pipefail
cd "$(dirname "$0")/../app"
flutter create --platforms=android --project-name zhique --org com.zhique . || true
flutter pub get
flutter build apk --release
mkdir -p ../dist
cp build/app/outputs/flutter-apk/app-release.apk "../dist/智阅-Android.apk"
ls -lh ../dist
