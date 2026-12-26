# Apxel Voice

打开 `~/Applications/Apxel Voice.app`，按 **⌃⌥V** 唤起浮窗。标题栏显示模型和推理位置。旧版 Apxel Desk MiniCPM 仍使用 ⌃⌥M。两者独立安装，macOS 分别记录授权。

## 第一次使用

1. 点麦克风，允许麦克风访问。说「请帮我打开计算器」，再点 ✓。单条录音最长 12 秒。设备端中文语音识别可辅助生成候选项、识别算式和监听停止口令。没有听写结果时仍可用原音选择应用或可用按钮。
2. 核对录音时长和操作卡。点缩略图可放大。点**发送给 Studio**后才发送本条录音和卡片。直接在 Studio 使用时点**本机推理**。
3. 查看 MiniCPM-o 4.5 选中的操作，点**确认执行**。启动应用后，浮窗会检查它是否已经出现在前台。
4. 读取控件、点击或输入需要额外授权。点**去授权**，在系统设置的**隐私与安全性 → 设备控制和数据访问**（部分系统叫**辅助功能**）中打开 **Apxel Voice**。回到计算器，点浮窗的刷新按钮更新目标。
5. 试说「点击显示边栏」，执行后核对按钮是否已变为「隐藏边栏」。说「点击隐藏边栏」可恢复。若提示无法确认结果，请先查看目标窗口，避免重复操作。

每次预览有效 60 秒。点**取消**或**停止**、按 **Esc** 可放弃后续步骤，双击 Esc 隐藏浮窗。开启「执行期间在本机听取停止口令」后，在面板显示监听提示时可说「停一下」。停止口令仅在本机处理。已完成的操作会保留。

## 多步任务和图片

- 「打开计算器，然后标出显示边栏」会先启动应用，再读取窗口并请求模型定位控件。标注保留 45 秒，可接着说「点击它」。第二步需单独确认。
- 「打开计算器，帮我算一下 128 乘以 36，再把结果告诉我」会把听写出的算式放进操作卡。模型选中后，核对七个按键并确认一次。请从空白计算器开始，程序不会自动清空已有输入。每一步核对前台窗口和按键，无法确认时停止。等号后的新显示值与本地验算一致才报告结果。点扬声器可开启朗读。支持两个 0 至 9999 的整数和一个四则运算符。
- 默认不采集屏幕。导入图片、框选区域或用「… → 跟随目标窗口」后，直接语音模式会将一帧画面附在操作卡下方。确认前请检查画面和控件标签。跟随约每秒在本机刷新一次，切换应用即停止。框选和跟随需要录屏权限。
- 若只想发送文字，请关闭「… → MiniCPM-o 直接听取录音」，或键入指令。此时可用图片问答和起草文稿。新文稿保存在 `~/Documents/Apxel Desk/`。向已有输入框插入文字会替换当前选区。直接语音模式的录音会包含口述的文字。

## 推理与执行边界

笔记本通过 Tailscale SSH 连到 `mac-studio6`。Studio 直接运行本机脚本。操作卡最多列出 32 个本机候选项。桌面操作只用 MiniCPM-o 4.5，模型仅能选编号。0 表示取消或没有匹配项。无效编号、目标冲突、超时和推理失败都会中止。模型输出不能直接作为命令执行。网页控件只供查看和标注。切换到本机 Qwen3 模式后仅支持问答和图片文字识别。

语音请求用 16 kHz 单声道 PCM 和一张 JPEG。Studio 在录音末尾附加固定的中文输出格式提示。MiniCPM-o 4.5 使用 Q4_K_M 主模型及 F16 音频、视觉编码器，前向推理由 llama.cpp Metal 和 libomni-fused 完成。apxinf-metal 的 apxinf-mlx 在 GPU 上从完整词表的 logits 选择输出 token。每轮结束清除推理缓存和临时输入文件，同一会话可复用权重。客户端空闲 90 秒关闭连接，服务端等待下一轮最多 120 秒。与其他实验共用 Metal 锁，最多排队 45 秒。文字和图片问答沿用 desk-minicpm.py。

## 构建与自检

本机运行 `bash build.sh` 生成 `build/Apxel Voice.app`。使用 Swift、Rust、本地 Cargo 缓存和 MLX SDK。首次构建从 APXINF_ROOT 链接源码至 Brain/apxinf。重新打包会改变临时签名，可能要求重新授权。

Studio 使用现有的 `~/Research/minicpm-o` 模型、llama-omni-cli 的 CMake 构建目录、融合版动态库和脚本中列出的音频资源。保留旧版服务。

```sh
cd ~/Research/ApxelDesk
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export APXINF_ROOT="$HOME/Research/apxinf-minicpm-perf"
export MLX_ROOT="$HOME/Research/apxinf-tts-249/devlocal/tts-review/sdk/mlx"
bash build.sh
/usr/bin/python3 Support/build_voice.py
bash Support/make_guide.sh
install -m 600 Support/voice.py ~/Research/minicpm-o/perf/desk-voice.py
install -m 600 Support/vision.py ~/Research/minicpm-o/perf/desk-minicpm.py
```

在客户端目录生成合成语音并测试。第一项自检会自动确认打开计算器，在附有冲突菜单的画面上请求日历并取消，检查拒绝指令和算式预览。第二项需要安装版辅助功能授权，只向模型提供计算器的一部分标准按钮，点击两次边栏开关并核对状态。检查各自日志末尾是否为 PASS。测试不录制麦克风，也不按数字键。

```sh
app="$HOME/Applications/Apxel Voice.app"
bash Support/voice_samples.sh build/voice-check/samples
cd build/voice-check
"$app/Contents/MacOS/ApxelDesk" --check-voice "$PWD/samples"
open -n -g -W --stdout "$PWD/ax.log" "$app" --args --check-voice-ax "$PWD/samples"
cat ax.log
```
