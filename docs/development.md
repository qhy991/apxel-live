# 构建和验证 Apxel Live

[项目首页](../README.md) · [操作指南](guide.md) · [构建 5.5](#构建-55) · [电脑任务自检](#电脑任务自检) · [离线自检](#离线自检)

只想试一下电脑任务如何预览、点击和核对结果？在 Apple Silicon Mac 上安装 Xcode，进入仓库根目录，运行 [无模型练习](#电脑任务自检)。完整应用还需要下列依赖。

## 权重和构建

目标平台为 Apple Silicon、macOS 14 或更高版本。以下命令都从仓库根目录运行。先准备 4.5 环境，需要原生双工再加入 [5.5](#构建-55)。

### 核对 MiniCPM-o 4.5 权重

把三个文件按以下目录结构放到 `~/Models/MiniCPM-o-4_5-gguf`。应用从本机目录加载权重。校验值对应 OpenBMB 仓库版本 `47eeee5b877167846601d816a192f9a2ee62fc25`，三项都应显示 `OK`。

```sh
(cd "$HOME/Models/MiniCPM-o-4_5-gguf" && shasum -a 256 -c - <<'SUMS'
1237a97ee081b8abebc47aa7dad565701e8f5f904cdc92f6723ac4281bbc0932  MiniCPM-o-4_5-Q4_K_M.gguf
d5b188ac7feaf98e17175c3f9bd14bf269301bfd187439fdaa3e3a494fc32ef7  audio/MiniCPM-o-4_5-audio-F16.gguf
1453678cc4e4fe18de241952962e234f265cb8dda780773526103ab8ba82f421  vision/MiniCPM-o-4_5-vision-F16.gguf
SUMS
)
```

### 准备编译环境

- 安装完整 Xcode 和 Metal 工具链、CMake、Rust 和 Cargo。应用还用到 `/usr/bin/python3`。请确认 macOS 已安装 Tingting 中文声音，打包时会用它合成测试录音。
- 将 `MLX_ROOT` 设为本机 MLX SDK 的绝对路径。脚本需要 `lib/libmlx.dylib` 和 `lib/mlx.metallib`。如果该版本链接了 `libjaccl.dylib`，也要把它放在同一个 `lib` 目录。
- 将 `APXINF_ROOT` 设为 [apxinf-metal](https://github.com/qhy991/apxinf-metal/tree/8ea4e61486b66e9b95f679edc6f1f1444b387a8a) 源码的绝对路径。构建所用的工作树基于 `8ea4e61`。若已有 `Brain/apxinf`，确认它指向这份源码。
- 把 [tc-mb/llama.cpp-omni](https://github.com/tc-mb/llama.cpp-omni/tree/eefebf4e399a3cc99119cb097d6f4c9e8f329365) 的 `eefebf4` 版本放到 `~/Research/minicpm-v-ios-deploy/app/llama.cpp-omni`。构建脚本从这里复制编码器资源。

打包以离线方式运行 Cargo。首次构建先让 Cargo 找到本地依赖，并联网缓存锁定的包。

```sh
test -d Brain/apxinf || ln -s "${APXINF_ROOT:?请设置 APXINF_ROOT}" Brain/apxinf
cargo fetch --locked --manifest-path Brain/Cargo.toml
```

### 编译编码器并打包

请使用下面的构建目录和 Unix Makefiles。[build_voice.py](../Support/build_voice.py) 会从生成的 `flags.make` 和 `link.txt` 读取编译与链接参数。

```sh
src="$HOME/Research/minicpm-v-ios-deploy/app/llama.cpp-omni"
out="$HOME/Research/minicpm-o/build"
cmake -S "$src" -B "$out" -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=OFF -DLLAMA_OPENSSL=OFF \
    -DGGML_OPENMP=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_SERVER=OFF \
    -DLLAMA_BUILD_TOOLS=ON -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_UI=OFF
cmake --build "$out" --target ggml-metal-lib llama-omni-cli --parallel 4
bash build.sh
```

构建完成后，脚本会校验签名。打开 `build/release.noindex/Apxel Live.app` 试用。需要安装时，先退出 Live，备份已有版本，再将新应用复制到 `~/Applications`。辅助功能和录屏等授权与签名有关，重新打包后可能需要再次授权。

### 可选的低内存模式

要试用 MiniCPM-o 解码器的权重直读，请先确认 `Brain/apxinf` 指向提供 `apxinf_mlx::Array::from_file_at` 的版本，再运行 `APXEL_MLX_FILE_READ=1 bash build.sh`。直读省去每个张量的临时缓冲区和一次复制，并允许在浮窗切换分层读取。缺少接口会编译失败，读取出错会中止加载。常驻模式加载成功后，`desk-voice-engine` 输出 `mlx-file-read tensors=399 bytes=…`。直接运行引擎时设 `APXEL_STREAM_LAYERS=1` 可验证低内存模式，第一次遍历模型和计算输出时分别记录 `mlx-stream-layers layers=36` 和 `mlx-stream-head rows=151748 tiles=10`。默认构建仍使用原加载方式。

## 构建 5.5

在已有 4.5 构建环境中，把 [OpenBMB/llama.cpp-omni](https://github.com/OpenBMB/llama.cpp-omni/tree/0f7114f0cbe46ae487f6befe2ccd38afaff20ff2) 的指定版本放在独立目录，避免覆盖 4.5 的编码器。首次准备和打包可用以下命令。

```sh
export APXEL_OMNI55_ROOT="$HOME/Research/minicpm-o/o55"
git clone https://github.com/OpenBMB/llama.cpp-omni "$APXEL_OMNI55_ROOT/src"
git -C "$APXEL_OMNI55_ROOT/src" checkout --detach 0f7114f0cbe46ae487f6befe2ccd38afaff20ff2
bash build.sh
```

每次打包 5.5 都要设置 `APXEL_OMNI55_ROOT`。未设置时，构建脚本会从产物中移除 5.5 的程序和参考音频。

把完整的 Q4_K_M 包放到 `~/Models/MiniCPM-o-5_5-gguf`。本地推理读取主文件 `MiniCPM-o-5_5-Q4_K_M.gguf`、`vision/MiniCPM-o-5_5-vision-F16.gguf` 和 `audio/MiniCPM-o-5_5-audio-F16.gguf`。原生双工还需要原包内完整的 `tts/` 和 `token2wav-gguf/` 目录。打包脚本用本机 Tingting 合成一句「你好」作为语音参考和离线测试输入。复制后应对照来源校验 SHA-256。程序会检查文件大小，忽略临时的 `.part` 文件。

在浮窗的 **… → 本机模型** 选择版本。默认 4.5 使用 apxinf-metal。5.5 使用独立的 llama.cpp-omni 进程，不预加载。内存低于 32 GiB 时，解码器在 CPU 上按需读取文件，视觉和语音编码仍使用 Metal。内存达到 32 GiB 时，专家权重留在 CPU，其他解码层也可使用 Metal。选错权重或回执不符时停止。要切回 4.5，请先结束或清空任务。

5.5 的 Q4_K_M 主文件约 19.7 GiB。16 GB Mac 上即使使用按需读取，也可能每次都要从磁盘读取大量数据。建议先用「只引导」熟悉响应时间，等待模型时可以按 Esc 停止。

切换适用于图片问答、单步语音选项、电脑任务的模型规划和新的发布推理。多步任务的语音听写和朗读仍由 macOS 提供。5.5 暂用单张全图，细小控件建议先放大。选择本机模型不会把已有的 Gemini 链接创作改为离线流程。

## 电脑任务自检

### 无模型练习

```sh
bash Tests/practice.sh --buttons-only
```

运行时保持前台应用不变。脚本在禁网沙盒中操作测试进程自己的 AppKit 控件。它核对单次点击、点击后中断不重放，以及一次确认后依次点击「显示选项」「选择蓝色」并读回「已选蓝色」。看到 `PASS in-process AppKit` 表示三项通过。它不需要模型或系统辅助功能权限。

### 带模型的练习

执行 `bash build.sh` 后，运行 `bash Tests/practice.sh`。它在禁网环境中调用本机模型，直接向测试进程自己的 AppKit 控件和画板派发事件。期间保持前台应用不变。看到 `PASS in-process AppKit` 表示重名控件、缩图落点和文字核对均通过，推理中取消后没有执行动作，恢复后两步点击和无文字落点均正确。这个测试不覆盖系统权限或跨进程输入。

### 实际操作练习窗口

要验证系统事件，先执行 `bash Tests/build-lab.sh`。每轮单独打开全新的练习窗口，保持前台并让出鼠标。测试仅接受 ApxelLab 的初始窗口。下面的示例会让安装版实际点击红圆，自动确认练习窗口内的一个坐标，由画板独立打印落点。去掉第一条 `open` 的 `--args --pad` 和第二条的 `--pad` 可测两步按钮流程。

```sh
lab="$PWD/build/computer/ApxelLab.app"
live="$HOME/Applications/Apxel Live.app"
open -n --stdout "$PWD/build/computer/lab.log" "$lab" --args --pad
sleep 2
open -ngW --stdout "$PWD/build/computer/result.log" "$live" --args --check-computer-lab --pad
cat build/computer/{lab,result}.log
```

将 `--check-computer-lab` 换为 `--check-computer-events` 可测翻页、滚动、双击、拖动和拒绝旧截图。把两处 `--pad` 同时换为 `--input` 可对练习输入框测试写入与回读。

## 离线自检

### 原生双工

检查原生入口和任务预览可用下列命令。第二条会加载真实 5.5 模型，验证合成输入、非静音输出、撤回和恢复聆听，耗时可能达数分钟。两条都不会使用麦克风或扬声器。

```sh
live="build/release.noindex/Apxel Live.app/Contents/MacOS/ApxelDesk"
"$live" --check-computer-native -MiniCPMVersion 5.5
"$live" --check-computer-native-audio -MiniCPMVersion 5.5
```

### 语音菜单、规划和发布草稿

下列检查只使用模拟菜单、合成语音和临时草稿，检查换序、取消、单步规划、AI Infra 分类与标题，不执行桌面动作或提交草稿。在已打包 5.5 的机器上运行。

```sh
base=build/OmniChecks.app/Contents
mkdir -p "$base/MacOS" "$base/Resources"
cp "build/release.noindex/Apxel Live.app/Contents/MacOS/desk-omni55" "$base/MacOS/"
cp Support/voice.py "$base/Resources/"
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -warnings-as-errors \
  Sources/{Actions,ComputerAction,ComputerSurface,Inference,ActionCard}.swift Publisher/{Draft,CalendarPlan,PublisherBrain,TitleSource}.swift \
  Tests/OmniChecks.swift -o "$base/MacOS/Check"
bash Support/voice_samples.sh build/offline/samples
"$base/MacOS/Check" --check-menu build/offline/samples -MiniCPMVersion 5.5
"$base/MacOS/Check" --check-planner - -MiniCPMVersion 5.5
"$base/MacOS/Check" --check-dialogue - -MiniCPMVersion 5.5
"build/release.noindex/Apxel Live.app/Contents/MacOS/ApxelDesk" --check-computer-dialogue -MiniCPMVersion 5.5
"$base/MacOS/Check" --check-draft - -MiniCPMVersion 5.5
```

### 安装版的浮窗和语音

`--check-panel` 用独立的偏好设置检查展开和收起时的拖动区域、位置恢复、边缘限制、隐藏和复位。它会在当前目录导出两张面板截图。实测拖动时，可分别拖动展开窗的标题和收起窗的六点手柄，再重启应用并按 **⌃⌥J**，检查位置是否保留。

下列命令在独立禁网沙盒下运行。先退出正在运行的 Apxel Live 以便测试进程注册快捷键。`--check-live` 用合成语音模拟松键后的录音交付，验证取消、推理中改令、取回文字及 Chrome 与 Google 两种提案。测试会注册快捷键，但不模拟物理按键，不打开浏览器。语音自检用合成录音和固定听写提示，自动确认打开计算器，在附有冲突编号的图片上选中日历后取消，验证拒绝指令及七步算式预览。测试不录制真人声音，不按数字键。请逐项检查结果末尾的 PASS。

```sh
bash Support/voice_samples.sh build/offline/samples
cd build/offline
bin="$HOME/Applications/Apxel Live.app/Contents/MacOS/ApxelDesk"
policy='(version 1)(allow default)(deny network*)'
/usr/bin/sandbox-exec -p "$policy" "$bin" --check-panel
/usr/bin/sandbox-exec -p "$policy" "$bin" --check-live "$PWD/samples"
/usr/bin/sandbox-exec -p "$policy" "$bin" --check-voice "$PWD/samples"
```

另有一项 `--check-image` 需要自备测试截图。图片中紫色卡片上的文件总大小应含有 `1.41`，测试会在回答中查找这个数值。仓库不附带该图片。

安装版获得辅助功能权限后，可以运行 `--check-voice-ax` 并传入同一录音目录。可在目录后追加 `-MiniCPMVersion 5.5`，仅为这次自检选择模型。首次切换边栏时，自检会模拟一次切换应用的通知，验证重新核对和确认执行需要分两步。如果计算器在识别期间退到后台，仅此自检会尝试切回原计算器并代为确认。程序会真实切换边栏两次，逐次核对浮窗反馈和实际按钮，不开启麦克风。

## 4.5 的本地推理

在支持权重直读的构建中，选择 MiniCPM 模式，可在浮窗「…」里切换 **MiniCPM 低内存模式**。首次设置前，浮窗默认关闭，ZIP 预览和发布在内存不超过 16 GiB 的 Mac 上默认开启。手动切换后，浮窗和之后启动的发布进程都使用你保存的选择。本地文字聊天不受影响。

低内存模式跳过录音预加载。它只读取用到的词向量，逐层计算 36 层并保留后续步骤需要的 KV，最后分 10 块计算完整词表的分数。生成每个新词元都要再次读取各层，长回答会更慢。

语音和图片通过本机管道进入应用内的工作程序。单步直接语音采用 16 kHz 单声道 PCM，录音末尾加入操作编号提示。本机临时目录中的音频和图像在正常处理结束后删除。权重在会话内复用。客户端空闲 90 秒或收到严重内存压力通知时释放模型。另一实例不能同时加载同一套模型。

电脑任务对同一帧的目标文字核验和位置标注共用一次 OCR。点名的按钮唯一、控件少且文字已匹配时，或者画面仅识别出少量大图标时，程序可以把模型输入缩到一块视觉图像的像素预算。点击位置和用户确认预览仍依据原始画面。缩图只接受符合候选范围的编号点击，其他动作需要重新读取完整画面。重名、密集界面和重试时保留原始分辨率。

工作进程只保留上一帧。标注 JPEG 完全一致时直接复用全部投影，最多 512 行的视觉前缀逐项比对浮点位模式后可复用各层 KV。JPEG 变化时清空旧视觉 KV，重新预处理整张图。仅复用同一位置、尺寸和归一化数据逐字节一致的视觉分块。问题、操作记录和生成内容每次重新处理。普通图片或直接语音请求会清除视觉缓存。

- **语言模型**由 [weights.rs](../Brain/src/weights.rs) 和 [decode.rs](../Brain/src/decode.rs) 使用 apxinf-metal 的 apxinf-mlx 在 Metal 上执行。逐矩阵加载 36 层 Qwen3 主干的 Q4_K_M 权重。Q4_K 重排为 32 元素分组的 4-bit 矩阵，Q6_K 保留 16 元素分组尺度。最后一个位置投影到完整词表，再用贪心解码产生 token。
- **多模态输入**使用本地 libomni 编码 F16 音频与视觉特征。llama 模型以 vocab_only 打开，只提供分词与词表。应用不创建第二个语言模型上下文。
- **单步模式**枚举至多 32 个候选项。短语音菜单在不带截图、最多 16 个选项时按需缩小至单张视觉分块的像素预算。附有用户画面时继续使用原尺寸。只接收合法操作编号，0 表示取消。目标冲突、过期或无效响应会停止。单步模式下网页控件仅可查看和标注。菜单另有用户主动选择的本机 Qwen3 问答模式，不能执行桌面操作。
