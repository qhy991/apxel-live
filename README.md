# Apxel Desk MiniCPM

运行 `~/Applications/Apxel Desk MiniCPM.app`，按 **⌃⌥M** 或点菜单栏带放大镜的波形图标唤起浮窗。标题下方显示当前模型与推理位置。旧版 Apxel Desk 继续使用 ⌃⌥空格，两版的系统权限独立。

## 让 MiniCPM-o 4.5 选择操作

1. 输入 `我想算一算今天的开销，帮我打开适合做加减乘除的工具。`，按回车。
2. 滚动查看目标和候选列表。点**发送给 Studio**，在 Mac Studio 上直接使用时点**本机推理**。
3. 面板会显示模型选中的编号和操作。看到**打开计算器**后点**确认执行**，检查计算器是否已在前台。
4. 如需操作窗口控件，点**去授权**。在系统设置的**隐私与安全性 → 设备控制和数据访问**中开启 **Apxel Desk MiniCPM**，部分系统显示为**辅助功能**。切回计算器并唤起浮窗。
5. 点列表图标查看本机读到的控件。若有「显示边栏」，可输入 `点击显示边栏`。检查模型选择、应用和控件高亮后再执行。用 `点击隐藏边栏` 恢复原状。如果回读不确定，先查看目标窗口，避免重复点击。

也可以输入 `打开计算器，然后标出显示边栏`。启动后，第二步会重新读取控件并请求模型判断。标注保留 45 秒，可继续说 `点击它`。每次预览有效 60 秒。按 **Esc** 或点**停止**取消后续步骤，连按两次 Esc 隐藏浮窗。已执行的操作会保留。

## 模型和数据

本机从指令中识别操作类型，枚举已安装应用或可用控件。每轮最多提供 32 项。MiniCPM-o 4.5 收到编号卡片及文字列表，选择下一步编号。没有符合目标的操作应回答 0。无效编号、模型错误和超时都会停止本轮。应用不执行模型输出的命令文本。用户确认点击或输入后，本机会复核目标窗口、控件和选区。网页控件仅供查看和标注。

默认不采集屏幕。笔记本通过 Tailscale 和 SSH 将预览内容发给 `mac-studio6`。Studio 使用 `~/Research/minicpm-o/perf/desk-minicpm.py` 调用 llama.cpp 的 `llama-mtmd-fused`、MiniCPM-o 4.5 Q4_K_M 和 F16 视觉投影。直接在 Studio 运行时使用同一脚本处理本机请求。模型路径与参数见 `Support/vision.py`。脚本使用临时目录处理单次请求，与其他实验共用 Metal 锁，最多等待 45 秒。

桌面操作不调用 GPT，也不回退到其他模型。菜单中的**切到本机 Qwen3 问答**只提供本机文字问答和图片文字识别，使用 Apple Vision 和 apxinf-metal 上的 Qwen3-0.6B。切回 MiniCPM-o 后才能发出桌面操作指令。

## 图片、语音和文稿

- 导入图片或框选区域后提问。确认后发送这一帧和问题。点缩略图旁的 **×** 恢复桌面指令。
- 在 **… → 跟随目标窗口** 中启用本机预览，约每秒更新一帧。跟随期间发出点击、标注、输入指令时，该帧随目标和操作列表一并送入模型。切换应用会停止跟随。框选和跟随需要录屏权限。发送前检查画面和标签有无敏感信息。
- 点麦克风开始中文听写，再点一次结束。授权麦克风与语音识别并安装设备端中文语音资源后使用。点扬声器可以朗读回答。
- 输入 `起草一条提醒明天下午三点开会的通知`，核对模型生成的全文再确认。应用在 `~/Documents/Apxel Desk/` 新建文本文件并请求文本编辑打开。
- 对已有文稿，先放好光标，再输入 `输入 明天下午三点见`。该指令的待写文字留在本机。确认时检查选区，文字会替换现有选区。

## 构建和实测

在现有开发环境运行 `bash build.sh`，产物为 `build/Apxel Desk MiniCPM.app`。脚本使用 Swift、Rust、已缓存的 Cargo 依赖和本机 MLX SDK。首次构建时，`APXINF_ROOT` 指向 apxinf-metal 源码，脚本将它链接到 `Brain/apxinf`。已有链接时以链接为准。重新构建可能改变临时签名，安装后可能需要重新授权。

在 Mac Studio 上使用完整的 Xcode 和对应的 SDK。部署新版推理脚本时保留旧版的 `desk-vision.py`。

```sh
cd ~/Research/ApxelDesk
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export APXINF_ROOT="$HOME/Research/apxinf-minicpm-perf"
export MLX_ROOT="$HOME/Research/apxinf-tts-249/devlocal/tts-review/sdk/mlx"
bash build.sh
install -m 600 Support/vision.py ~/Research/minicpm-o/perf/desk-minicpm.py
```

下列自检会向 MiniCPM-o 提交测试目标和已安装的候选应用名。正序选择后取消，倒序选择通过后自动确认打开计算器，并在当前目录导出面板图片。单独的 `--check-minicpm-ax` 还需要新版辅助功能授权，会把计算器的部分标准按钮名称交给模型，自动确认边栏开关并检查是否恢复。两项测试均需核对日志末尾的 `PASS`。

```sh
app="$HOME/Applications/Apxel Desk MiniCPM.app"
"$app/Contents/MacOS/ApxelDesk" --check-minicpm
open -n -g -W --stdout "$PWD/ax.log" "$app" --args --check-minicpm-ax
cat ax.log
```

交互设计参考 OpenAI 的[《认识 Skydive》](https://openai.com/zh-Hans-CN/index/meet-skydive/)。当前支持限定操作、分步确认和单帧推理，尚不支持任意应用中的自主连续操作。
