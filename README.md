# 在 Mac 上使用 Apxel Desk

从 `~/Applications/Apxel Desk.app` 启动。按 **⌃⌥空格** 或点菜单栏的波形图标唤起浮窗。应用操作当前这台 Mac 的桌面。笔记本连接 Mac Studio 时，Studio 只负责看图。

## 试一次桌面操作

1. 输入 `打开计算器`，按回车。核对预览后点**确认执行**。浮窗会显示计算器是否已到前台。
2. 要点击其他应用里的控件，点浮窗底部的**去授权**。在**系统设置 → 隐私与安全性 → 辅助功能**中开启 Apxel Desk。切回计算器，再次唤起浮窗。
3. 输入 `标出 7`。检查高亮位置。如果出现多个结果，先选中目标控件。
4. 输入 `点击它`，核对应用和按钮，再点**确认执行**。检查计算器显示的数字。如果应用无法读回结果，先查看目标窗口，避免重复点击。

也可以直接输入 `打开计算器，然后点击7`。启动和点击分两次确认。标出的控件保留 45 秒，操作预览保留 60 秒。

按 **Esc** 停止后续步骤，连按两次隐藏浮窗。也可以点**停止**或**取消**。已经完成的操作会保留。要退出应用，打开 **… → 退出 Apxel Desk**。

## 编辑文字

- 要生成新文稿，输入 `起草一条提醒明天下午三点召开性能复盘会的通知`。核对全文再确认。应用在 `~/Documents/Apxel Desk/` 新建文本文件，回读内容后请求文本编辑打开。
- 要向已有文稿插入文字，先在文本编辑中放好光标。唤起浮窗并输入 `输入 明天下午三点见`。确认前检查选区，插入内容会替换选中文字。
- 要查看应用能识别哪些控件，点输入框下方的列表图标。网页区域仅支持查看与标注。可点击和可输入的范围由 `Sources/Desktop.swift` 限定。控件名称匹配可能有误，执行前请检查高亮位置。

## 询问屏幕内容

1. 点图片图标导入文件，或点取景框图标框选屏幕。只有屏幕取景和窗口跟随需要**屏幕与系统音频录制**权限。按系统提示授权后重启应用。
2. 要跟随正在使用的应用，在 **…** 中选**跟随目标窗口**。本机约每秒更新一帧。切换应用会停止跟随。有多个窗口时先检查缩略图，必要时改用框选。
3. 输入问题。默认由 Apple Vision 识别文字，再由本机 apxinf-metal 上的 Qwen3-0.6B 回答。提问时画面会冻结。要恢复桌面指令，点缩略图旁的 **×**。
4. 要看图表或辨认颜色，在 **…** 中勾选**图片用 Mac Studio 分析**。每次确认后，应用通过 Tailscale 和 SSH 把该帧及问题发送到 `mac-studio6`。请先移除画面中的敏感信息。直接在 Studio 上使用时，选择**图片用本机 MiniCPM-o 分析**，图片留在 Studio。

Mac Studio 通过 `~/Research/minicpm-o/perf/desk-vision.py` 调用 MiniCPM-o 4.5 的 llama.cpp 多模态运行程序。脚本从标准输入接收请求，使用临时目录存放单帧图片，完成后清理。应用不需要开启 HTTP 服务。

## 使用中文语音

点麦克风并允许**麦克风**和**语音识别**。说完后再点一次结束。转写完成后会提交指令。桌面操作仍需确认。要听回答，点浮窗右上角的扬声器。听写需要 macOS 的设备端中文语音资源。

## 在现有开发环境构建

在项目根目录运行 `bash build.sh`。产物位于 `build/Apxel Desk.app`。脚本使用 Swift、Rust、已缓存的 Cargo 依赖和本机 MLX SDK。首次构建时，`APXINF_ROOT` 指向 apxinf-metal 源码，脚本将它链接到 `Brain/apxinf`。已有链接时以链接为准。

在 Mac Studio 上使用完整的 Xcode 和对应的 SDK。

```sh
cd ~/Research/ApxelDesk
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export APXINF_ROOT="$HOME/Research/apxinf-minicpm-perf"
export MLX_ROOT="$HOME/Research/apxinf-tts-249/devlocal/tts-review/sdk/mlx"
bash build.sh
```

模型权重独立保存在 `~/Models/Qwen3-0.6B` 或 `~/Research/checkpoints/Qwen3-0.6B-c1899de2`。本地签名的应用重新构建后，macOS 可能需要重新授权。安装前先退出旧版。

交互设计参考 OpenAI 的[《认识 Skydive》](https://openai.com/zh-Hans-CN/index/meet-skydive/)。本版本支持分步确认和单帧提问，尚不支持连续视频推理或任意跨应用任务的自主规划。
