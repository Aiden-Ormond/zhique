#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""智阅图标生成器。

唯一图标来源: /storage/emulated/0/成绩系统/logo.png (144x144 PNG, 品牌蓝 #4285F4)
本脚本只做尺寸缩放 / 透明边距 / 多尺寸 ICO 封装，不重绘、不改色。
输出:
  app/assets/images/logo.png               应用内品牌图
  app/android/app/src/main/res/mipmap-*/   传统 Launcher Icon
  app/android/app/src/main/res/mipmap-*/ic_launcher_foreground.png  Adaptive Icon 前景
  app/android/app/src/main/res/values/ic_launcher_background.xml      Adaptive Icon 背景色
  app/windows/runner/resources/app_icon.ico  EXE/窗口/任务栏 多尺寸图标
  installer/app_icon.ico                     安装程序图标
"""
import os
import shutil
from PIL import Image

SRC = "/storage/emulated/0/成绩系统/logo.png"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
APP = os.path.join(ROOT, "app")


def ensure(d):
    os.makedirs(d, exist_ok=True)


def contain(im, size, fill=0.92, bg=(0, 0, 0, 0)):
    """等比缩放到 size*size 画布内, 保持原图核心图形与颜色。"""
    canvas = Image.new("RGBA", (size, size), bg)
    inner = max(1, int(size * fill))
    scaled = im.resize((inner, inner), Image.LANCZOS)
    canvas.alpha_composite(scaled, ((size - inner) // 2, (size - inner) // 2))
    return canvas


def main():
    src = Image.open(SRC).convert("RGBA")
    # 统一裁掉纯透明外框, 让核心图形居中(不改变图形本身)
    bbox = src.getbbox()
    if bbox:
        src = src.crop(bbox)

    ensure(os.path.join(APP, "assets/images"))
    shutil.copyfile(SRC, os.path.join(APP, "assets/images/logo.png"))
    contain(src, 512).save(os.path.join(APP, "assets/images/logo_512.png"))

    # ---------- Android 传统图标 ----------
    dens = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    for d, px in dens.items():
        out = os.path.join(APP, f"android/app/src/main/res/mipmap-{d}")
        ensure(out)
        contain(src, px).save(os.path.join(out, "ic_launcher.png"))
        # adaptive icon 前景: 108dp 画布, 图形占 66dp 安全区
        fg = int(px * 108 / 48)
        contain(src, fg, fill=0.60).save(os.path.join(out, "ic_launcher_foreground.png"))

    # ---------- Adaptive Icon 背景色 (白底, 让品牌蓝图形完整可见) ----------
    ensure(os.path.join(APP, "android/app/src/main/res/values"))
    with open(os.path.join(APP, "android/app/src/main/res/values/ic_launcher_background.xml"), "w", encoding="utf-8") as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n')
        f.write('    <color name="ic_launcher_background">#FFFFFF</color>\n</resources>\n')

    # ---------- Windows ICO (多尺寸, 内嵌 PNG) ----------
    sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
    frames = [contain(src, s, fill=0.96) for s in sizes]
    ensure(os.path.join(APP, "windows/runner/resources"))
    ico_path = os.path.join(APP, "windows/runner/resources/app_icon.ico")
    frames[-1].save(ico_path, format="ICO", sizes=[(s, s) for s in sizes])
    ensure(os.path.join(ROOT, "installer"))
    shutil.copyfile(ico_path, os.path.join(ROOT, "installer/app_icon.ico"))
    # 交付目录顶层 logo.ico
    shutil.copyfile(ico_path, "/storage/emulated/0/成绩系统/logo.ico")

    print("icon ok:", ico_path, os.path.getsize(ico_path), "bytes")
    for d, px in dens.items():
        p = os.path.join(APP, f"android/app/src/main/res/mipmap-{d}/ic_launcher.png")
        print("android:", p, os.path.getsize(p))


if __name__ == "__main__":
    main()
