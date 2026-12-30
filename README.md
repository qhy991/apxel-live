# Apxel Live

打开 `~/Applications/Apxel Live.app` 后，应用驻留菜单栏。按 **⌃⌥J** 或点击菜单栏的波形图标显示或隐藏浮窗。首次显示在右下角。拖动左侧六个点、图标或标题即可移动，重启后保留位置。收起后点击波形、状态或箭头展开，点 **×** 隐藏。右键菜单栏图标可选「移到右下角」。

按住 **⌃⌥空格** 说「打开 Google」，松手后等待所选的本机 MiniCPM-o 给出建议。核对网址，再点**确认执行**。说「打开谷歌浏览器」只打开 Chrome。说「用 Chrome 打开 Google」会请求访问固定的 Google 首页。模型不能指定任意网址。前台出现 Chrome 不能证明网页已加载。

Apxel Live 首次录音需要允许麦克风，系统弹框出现时可先松手，授权后重新按住。按住说话时默认从录音开始预加载权重。推理只在本机运行。缺少推理组件或权重时会报错。

## 连续对话

把要操作的窗口放在前台，按 **⌃⌥J**，点亮 **电脑任务**，关闭「只引导」，再点输入框下方的 **连续对话**。允许麦克风和语音识别后，等浮窗显示「本机聆听中」。这个模式会自动朗读，无需按住快捷键。

1. 说「打开计算器，显示边栏」。核对预览，等播报结束后说「确认执行」。如果边栏已经显示，Live 会直接报告状态。
2. 想换目标时说「改成打开日历」。新目标需要重新确认。说「停一下」暂停，说「继续」重新核对。说「取消任务」丢弃进度。已执行的操作会保留。
3. 可以说「问屏幕，当前窗口里有什么」，确认后等模型回答。在同一个窗口五分钟内说「追问，刚才提到的第二项是什么」。每次都会重新截图，上一轮只保留一问一答。问答结果只供阅读和朗读。
4. 说「现在呢」询问进度，或「再说一遍」重听最近的反馈。说「结束对话」、点「结束」、按 Esc、收起或隐藏面板都会关闭监听。五分钟没收到新指令也会关闭。

只有初始目标和恢复预览允许语音确认。补充信息、多行或长目标、按键、输入、坐标点击、双击和拖动仍需要在面板核对。朗读期间可以打断和改口，不能语音确认。说「立即发布最新一篇」只会提示进入小红书预览。点击后会切换到原有语音发布流程，公开发布需要按发布面板单独确认。

连续对话采用 macOS 本机中文听写、回声处理和本机朗读，优先选择可用的增强中文女声。MiniCPM-o 负责屏幕问答和需要模型的桌面规划。启动应用和计算器边栏等明确操作可由 Live 直接核对执行。使用电脑任务需要辅助功能与屏幕录制权限。

## 5.5 原生双工（实验）

选择 **… → 本机模型 → MiniCPM-o 5.5**，点亮 **电脑任务**，关闭「只引导」。没有待确认或暂停的任务、输入框为空时，点 **原生双工**。加载期间不开麦，显示「正在听」后再说话。按 Esc、隐藏或点「结束」会关闭麦克风并释放模型。每轮最多五分钟。

这一入口使用同一个 5.5 会话接收 16 kHz 音频、判断聆听或回答，并经原生 TTS 和 Token2Wav 输出 24 kHz 音频。波形生成优先使用 llama.cpp-omni 的 Metal 后端。播放时保留回声消除后的输入。点「打断」或播放时检测到持续的较强声音会先停播，再在模型帧边界撤回回答。若撤回失败，本轮结束。环境噪声也可能触发打断。

面板显示处理上一秒音频所用的时间。16 GB Mac 可能需要几十秒处理一秒音频。推理期间合并相邻的低音量帧，待处理音频超过 8 秒会停止。要用语音连续确认电脑操作，请用 **连续对话**。原生双工只对话，完整短回复可点 **转为电脑任务草稿**，核对或编辑后按回车预览。模型回复不会自动操作电脑。

## 电脑任务

想先看建议，可以点亮 **电脑任务**，打开 **只引导**，输入或说出目标，点 **开始引导**。按提示自行操作，再点 **重新观察**。Apxel 会重新读取目标窗口，不会替你打开应用、点击、输入或调用语音和文字发布快捷指令。暂停后继续仍是引导。关闭引导会清除已暂停的任务。独立的菜单栏发布和已有排期不受影响。

先将目标窗口放到前台，按 **⌃⌥J**，点亮 **电脑任务**。输入目标或按住 **⌃⌥空格** 说话。核对目标应用和任务后，点 **确认执行**。首次操作需要在「系统设置 → 隐私与安全性」中给 `~/Applications/Apxel Live.app` 开启辅助功能和屏幕与系统音频录制。其他 Apxel 版本的授权相互独立。

- 简单指令可以试「打开计算器」「向下滚动一页」和「按下 Command+F」。明确的启动和翻页、查找等按键走本机解析。按键会再次预览，按下后界面如果没有可见变化，任务会暂停。
- 输入 `点击「显示选项」` 或 `点击显示选项`。确认任务后，若窗口里只有一个同名且允许操作的按钮，Apxel 会直接点击并核对变化，跳过模型规划。重名或停用时会暂停，点击结果不明时不会重试。
- 明确的顺序可以写 `打开计算器，然后打开日历`、`打开 Safari，然后按下 Command+F，再输入「MiniCPM」` 或 `点击「显示选项」，再点击「选择蓝色」，直到看到「已选蓝色」`。Live 在预览里列出步数。每步重新核对前台，按键和输入还要单独确认。点击必须唯一匹配，输入原文需用「」括起。无法核实已经发出的动作时停止，避免重放。部分应用打开查找框后没有可读控件变化，此时可能提前停止。
- 末尾的 `直到看到「…」` 指定必须出现的结果原文，程序会检查窗口标题、控件文字或本地 OCR。看到这段文字只能证明界面显示了它。
- 需要模型规划时，MiniCPM-o 会看到前台目标窗口的截图、控件和最近的操作结果。黑底数字标注候选位置。Apxel 每次只执行一步，然后重新观察。普通可按控件、滚动、悬停可以自动执行。位置点击、双击、拖动、输入和按键需要逐步确认。放大预览核对红圈，避免浮窗挡住落点。文字写入需要已聚焦的普通输入框，会替换选区。
- 按 **Esc**、点 **暂停** 或接管鼠标可打断执行。回到原应用，点 **继续任务** 再确认。暂停不会撤销之前的操作。切换模式、清空或退出会清除进度。最多观察 18 轮，连续三次无法确认进展会暂停。
- 电脑任务的语音由 macOS 在本机听写，需允许麦克风和语音识别。按住快捷键实际开始录音后，程序默认在后台预加载 MiniCPM-o。此时尚未读取目标窗口。菜单开启「执行期间在本机听取停止或改令」且显示监听提示时，可说「停一下」或「改成打开计算器」。改令会暂停旧目标并重新预览。没有本机中文听写资源时可输入文字。

支持计算器、文本编辑、访达、Chrome、Safari 等指定应用。识别到密码框、系统对话框、终端以及提交、删除等敏感控件会停止。网页和画面识别可能出错，请核对预览。联网浏览网页仍走浏览器的网络连接。小红书发布使用下方的专用确认流程。

## 单步模式的改口和取消

- 输入「打开计算器」或「用 Chrome 打开 Google」，核对应用名或网址，再点**确认执行**。关闭「MiniCPM-o 直接听取录音」后，本机听写也能走这条快捷路径。直接录音、附图和多步指令仍交给所选模型。
- 用语音选按钮时，如果推理期间切换了应用，Live 会完成这次识别并暂停。回到原窗口，点**重新核对**，检查高亮位置后再点**确认执行**。切回应用不会触发点击。原窗口暂时读不到时，等它显示后可以再次核对，预览仍在原定时间过期。窗口或按钮变化、预览过期时，请重新发出指令。
- 在推理或执行期间，可以按住快捷键说新指令，也可以在浮窗输入文字后按回车。提交新指令会停止旧任务的后续步骤。已发出的操作无法撤销。
- 如果旧任务有文字或本机听写，且未附图，可以点**取回指令**把最近一次被打断的文字放回输入框。请核对当前窗口和已经完成的步骤，再编辑提交。取回不会重放录音或执行旧操作。清空对话会清除这条记录。
- 若输入框已有草稿，按住快捷键会保留草稿。清空输入框后可再录音。按住满 12 秒或改点 ✓ 结束时，程序先显示录音预览。Esc 丢弃当前录音，随后松手不会触发推理。

## 点按录音和操作控件

1. 点麦克风，允许访问麦克风。说「请帮我打开计算器」，再点 ✓。单条录音最长 12 秒。
2. 查看操作卡，点缩略图可放大。点**本机推理**后，MiniCPM-o 会处理录音和操作卡。首次使用要加载权重，等待期间可以按 Esc 停止。
3. 核对模型建议，点**确认执行**。浮窗会检查计算器是否已在前台。打开应用无需辅助功能权限。
4. 若需读控件、点击或输入，点**去授权**。在「系统设置 → 隐私与安全性 → 设备控制和数据访问」（部分系统叫「辅助功能」）中开启 **Apxel Live**。切回计算器并刷新目标。说「点击显示边栏」，核对高亮后执行。再说「点击隐藏边栏」可恢复。
5. 需要用本机听写生成精确算式、输入文字或识别停止口令时，允许语音识别并准备好设备端中文听写资源。即使没有听写结果，模型仍可以直接从原始录音选择应用或可用按钮。

每次预览有效 60 秒。点**取消**、**停止**或按 **Esc** 可放弃后续步骤，连按两次 Esc 隐藏浮窗。开启「执行期间在本机听取停止口令」后，浮窗显示监听提示时可说「停一下」。已经执行的操作会保留。

## 单步模式的组合指令

- 试说「打开计算器，然后标出显示边栏」。启动应用后会重新读取窗口，再请求模型定位控件。标注保留 45 秒，可继续说「点击它」。点击前需单独确认。
- 试说「打开计算器，帮我算一下 128 乘以 36，再把结果告诉我」。程序把听写的算式放入候选列表。模型选中后，核对七个按键并确认一次。请从空白计算器开始，程序不会自动清空已有输入。只在等号后的显示值发生变化且与本地验算一致时报告结果。支持两个 0 至 9999 的整数和一个四则运算符。点扬声器可开启朗读。
- 默认不采集屏幕。导入图片、框选区域或启用「跟随目标窗口」后，直接语音模式会将一帧画面附在操作卡下方。框选与跟随需要录屏权限。跟随时约每秒在本机刷新，切换应用即停止。
- 关闭「MiniCPM-o 直接听取录音」可切到本机听写。输入问题或附图提问也使用本机 MiniCPM-o。新文稿保存在 `~/Documents/Apxel Desk/`。向已有输入框插入文字会替换当前选区。

## 本地运行结构

在支持权重直读的构建中，选择 MiniCPM 模式，可在浮窗「…」里切换 **MiniCPM 低内存模式**。首次设置前，浮窗默认关闭，ZIP 预览和发布在内存不超过 16 GiB 的 Mac 上默认开启。手动切换后，浮窗和之后启动的发布进程都使用你保存的选择。本地文字聊天不受影响。

低内存模式跳过录音预加载。它只读取用到的词向量，逐层计算 36 层并保留后续步骤需要的 KV，最后分 10 块计算完整词表的分数。生成每个新词元都要再次读取各层，长回答会更慢。

语音和图片通过本机管道进入应用内的工作程序。单步直接语音采用 16 kHz 单声道 PCM，录音末尾加入操作编号提示。本机临时目录中的音频和图像在正常处理结束后删除。权重在会话内复用。客户端空闲 90 秒或收到严重内存压力通知时释放模型。另一实例不能同时加载同一套模型。

电脑任务对同一帧的目标文字核验和位置标注共用一次 OCR。点名的按钮唯一、控件少且文字已匹配时，或者画面仅识别出少量大图标时，程序可以把模型输入缩到一块视觉图像的像素预算。点击位置和用户确认预览仍依据原始画面。缩图只接受符合候选范围的编号点击，其他动作需要重新读取完整画面。重名、密集界面和重试时保留原始分辨率。

工作进程只保留上一帧。标注 JPEG 完全一致时直接复用全部投影，最多 512 行的视觉前缀逐项比对浮点位模式后可复用各层 KV。JPEG 变化时清空旧视觉 KV，重新预处理整张图。仅复用同一位置、尺寸和归一化数据逐字节一致的视觉分块。问题、操作记录和生成内容每次重新处理。普通图片或直接语音请求会清除视觉缓存。

- **语言模型**由 `Brain/src/weights.rs` 和 `decode.rs` 使用 apxinf-metal 的 apxinf-mlx 在 Metal 上执行。逐矩阵加载 36 层 Qwen3 主干的 Q4_K_M 权重。Q4_K 重排为 32 元素分组的 4-bit 矩阵，Q6_K 保留 16 元素分组尺度。最后一个位置投影到完整词表，再用贪心解码产生 token。
- **多模态输入**使用本地 libomni 编码 F16 音频与视觉特征。llama 模型以 vocab_only 打开，只提供分词与词表。应用不创建第二个语言模型上下文。
- **单步模式**枚举至多 32 个候选项。短语音菜单在不带截图、最多 16 个选项时按需缩小至单张视觉分块的像素预算。附有用户画面时继续使用原尺寸。只接收合法操作编号，0 表示取消。目标冲突、过期或无效响应会停止。单步模式下网页控件仅可查看和标注。菜单另有用户主动选择的本机 Qwen3 问答模式，不能执行桌面操作。

## 电脑任务自检

运行 `bash Tests/practice.sh --buttons-only` 可在禁网环境下单独检查点名点击。它不加载模型，只操作练习窗口，验证一次确认后只点击一次、界面变化，以及点击后暂停不会重复执行。期间请保持前台应用不变。

执行 `bash build.sh` 后，运行 `bash Tests/practice.sh`。它在禁网环境中调用本机模型，直接向测试进程自己的 AppKit 控件和画板派发事件。期间保持前台应用不变。看到 `PASS in-process AppKit` 表示重名控件、缩图落点和文字核对均通过，推理中取消后没有执行动作，恢复后两步点击和无文字落点均正确。这个测试不覆盖系统权限或跨进程输入。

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

## 权重和构建

当前 Mac 的权重目录是 `~/Models/MiniCPM-o-4_5-gguf`。校验使用 OpenBMB 仓库版本 `47eeee5b877167846601d816a192f9a2ee62fc25` 的 SHA-256。已安装的应用无需联网下载。核对三个文件可运行以下命令。

```sh
(cd "$HOME/Models/MiniCPM-o-4_5-gguf" && shasum -a 256 -c - <<'SUMS'
1237a97ee081b8abebc47aa7dad565701e8f5f904cdc92f6723ac4281bbc0932  MiniCPM-o-4_5-Q4_K_M.gguf
d5b188ac7feaf98e17175c3f9bd14bf269301bfd187439fdaa3e3a494fc32ef7  audio/MiniCPM-o-4_5-audio-F16.gguf
1453678cc4e4fe18de241952962e234f265cb8dda780773526103ab8ba82f421  vision/MiniCPM-o-4_5-vision-F16.gguf
SUMS
)
```

本机已有构建环境。重新打包时，在项目根目录运行 `bash build.sh`，产物是 `build/release.noindex/Apxel Live.app`。应用依赖 macOS 的 `/usr/bin/python3` 和外部权重目录。辅助功能授权与签名绑定，重新签名可能需要再次授权。

编译需要完整 Xcode 和 Metal 工具链、CMake 的 Unix Makefiles、Rust、本地 Cargo 依赖、MLX SDK 以及可用的 Tingting 声音。Brain/apxinf 链接指向现有 apxinf-metal 源码，本次构建的工作树基于 `8ea4e61486b66e9b95f679edc6f1f1444b387a8a`。MLX_ROOT 指向对应的 MLX SDK。编码器源码取自 tc-mb/llama.cpp-omni 的 `eefebf4e399a3cc99119cb097d6f4c9e8f329365`，本机编译步骤如下。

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

要试用 MiniCPM-o 解码器的权重直读，请先确认 `Brain/apxinf` 指向提供 `apxinf_mlx::Array::from_file_at` 的版本，再运行 `APXEL_MLX_FILE_READ=1 bash build.sh`。直读省去每个张量的临时缓冲区和一次复制，并允许在浮窗切换分层读取。缺少接口会编译失败，读取出错会中止加载。常驻模式加载成功后，`desk-voice-engine` 输出 `mlx-file-read tensors=399 bytes=…`。直接运行引擎时设 `APXEL_STREAM_LAYERS=1` 可验证低内存模式，第一次遍历模型和计算输出时分别记录 `mlx-stream-layers layers=36` 和 `mlx-stream-head rows=151748 tiles=10`。默认构建仍使用原加载方式。

## 可选的 MiniCPM-o 5.5

在已有 4.5 构建环境中，把 [OpenBMB/llama.cpp-omni](https://github.com/OpenBMB/llama.cpp-omni/tree/0f7114f0cbe46ae487f6befe2ccd38afaff20ff2) 的指定版本放在独立目录，避免覆盖 4.5 的编码器。首次准备和打包可用以下命令。

```sh
export APXEL_OMNI55_ROOT="$HOME/Research/minicpm-o/o55"
git clone https://github.com/OpenBMB/llama.cpp-omni "$APXEL_OMNI55_ROOT/src"
git -C "$APXEL_OMNI55_ROOT/src" checkout --detach 0f7114f0cbe46ae487f6befe2ccd38afaff20ff2
bash build.sh
```

把完整的 Q4_K_M 包放到 `~/Models/MiniCPM-o-5_5-gguf`。本地推理读取主文件 `MiniCPM-o-5_5-Q4_K_M.gguf`、`vision/MiniCPM-o-5_5-vision-F16.gguf` 和 `audio/MiniCPM-o-5_5-audio-F16.gguf`。原生双工还需要原包内完整的 `tts/` 和 `token2wav-gguf/` 目录。打包脚本用本机 Tingting 合成一句「你好」作为语音参考和离线测试输入。复制后应对照来源校验 SHA-256。程序会检查文件大小，忽略临时的 `.part` 文件。

在浮窗的 **… → 本机模型** 选择版本。默认 4.5 使用 apxinf-metal。5.5 使用独立的 llama.cpp-omni 进程，不预加载。内存低于 32 GiB 时，解码器在 CPU 上按需读取文件，视觉和语音编码仍使用 Metal。内存达到 32 GiB 时，专家权重留在 CPU，其他解码层也可使用 Metal。选错权重或回执不符时停止。要切回 4.5，请先结束或清空任务。

5.5 的 Q4_K_M 主文件约 19.7 GiB。16 GB Mac 上即使使用按需读取，也可能每次都要从磁盘读取大量数据。建议先用「只引导」熟悉响应时间，等待模型时可以按 Esc 停止。

切换适用于图片问答、单步语音选项、电脑任务的模型规划和新的发布推理。多步任务的语音听写和朗读仍由 macOS 提供。5.5 暂用单张全图，细小控件建议先放大。选择本机模型不会把已有的 Gemini 链接创作改为离线流程。

## 离线自检

检查原生入口和任务预览可用下列命令。第二条会加载真实 5.5 模型，验证合成输入、非静音输出、撤回和恢复聆听，耗时可能达数分钟。两条都不会使用麦克风或扬声器。

```sh
live="build/release.noindex/Apxel Live.app/Contents/MacOS/ApxelDesk"
"$live" --check-computer-native -MiniCPMVersion 5.5
"$live" --check-computer-native-audio -MiniCPMVersion 5.5
```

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
/usr/bin/sandbox-exec -p "$policy" "$bin" --check-image "$HOME/Research/minicpm-o/catalog.png"
```

安装版获得辅助功能权限后，可以运行 `--check-voice-ax` 并传入同一录音目录。可在目录后追加 `-MiniCPMVersion 5.5`，仅为这次自检选择模型。首次切换边栏时，自检会模拟一次切换应用的通知，验证重新核对和确认执行需要分两步。如果计算器在识别期间退到后台，仅此自检会尝试切回原计算器并代为确认。程序会真实切换边栏两次，逐次核对浮窗反馈和实际按钮，不开启麦克风。

## 小红书发布

右键菜单栏波形图标，或点浮窗的「…」，打开「小红书发布」。

- **本机预览 ZIP…** 选择已有图文包，查看标题、正文、图片数量、群聊建议和用时。预览使用本机 MiniCPM-o 4.5，不会打开 Chrome、投递或发布。[预览方法](Publisher/README.md#本机预览-zip)
- **链接生成小红书…** 把公开 HTTPS 链接和制作要求发给 Chrome 中登录的 Gemini。选技术解读或观点分享，默认仅生成本机预览。只有在正式版中明确选择并确认后才会自动排期或立即发布。详见[链接预览与恢复](Publisher/README.md#从链接制作图文)。
- **恢复链接预览…** 选择一条已保存的任务，从本机 ZIP 打开预览，或在原 Gemini 对话中继续下载。[恢复](Publisher/README.md#恢复链接预览)不会重发指令、排期或发布。
- **立即发布最新一篇** 选中「下载」里修改时间最新的 `*_cards.zip`。也可以按住 **⌃⌥空格** 说「把下载目录下最新的一篇博客立即发布到小红书」，或在浮窗输入「立即发布最新一篇」。语音口令需要本机听写。
- **选择 ZIP 立即发布…** 可指定其他 ZIP。核对文件名并点「立即公开发布」才会开始提交。原文件留在原处，不会自动排期。
- **投递 ZIP 自动排期…** 从次日开始找空位。手动放进 `~/Apxel/待发布` 也会授权公开定时发布。后台队列不扫描「下载」。

自动排期按北京时间每个账号每天最多两篇。立即发布不受此限制，也不会改动已有排期。两种方式都会拦截重复提交，AI Infra 笔记需关联 Agent4Infra 群聊。保持 Mac 解锁，在 Chrome 登录配置的账号，提交期间避免切换窗口。可在同一菜单查看投递记录。详见[配置、回执和暂停方式](Publisher/README.md)。
### 语音改稿和确认

先在「小红书发布 → 语音发布演练…」选择 ZIP。演练只在本机做预览，已发布过的包也能练习。点击「完成演练」或说出当次确认口令都不会打开 Chrome。正式发布前，在浮窗的「… → 本机模型」里选好模型。

1. 按住 **⌃⌥空格** 说「把最新一篇小红书发出去」。也可在浮窗输入「立即发布最新一篇」，再点「开启语音」。本次只处理开始时选中的文件。
2. 看到「聆听中」后可以说「等一下，标题里加上 MiniCPM」「标题改成模型怎么边听边说」「暂停」「继续」「取消」或「进度」。改题后重新核对 AI Infra 分类。过长时请直接给出 20 字以内的新标题。输入框也接受同样的指令。
3. 核对封面、正文、标题、图片数和群聊。等播报结束后说「确认发布」加本次显示的两位数字，或点「立即公开发布」。每次更改和恢复都要重新确认。单说「继续」不会发布。确认前按 Esc 可取消，隐藏面板会暂停并关闭语音。
4. 确认后停止听取改令。请留出 Chrome 前台，提交期间无法撤回。只有账号、ZIP、图文与分类仍相符才会交接，发布结果以提交标记和笔记管理页核对为准。回执不明确时先查笔记管理，避免重复发送。

首句需要 macOS 本机中文听写来识别发布意图。单步模式开启「MiniCPM-o 直接听取录音」时，当前模型还会根据录音核对操作选项。电脑任务模式使用听写文本。准备期间的插话和播报使用本机听写、语音处理与朗读。5.5 尚未用原生全双工控制发布。连续五分钟没有有效指令会关闭监听，已显示的确认会过期。没有麦克风或语音识别权限时可以改用文字和按钮。

交互参考了 [ThinkFlowLab 的 Dry run](https://github.com/ThinkFlowLab/openSkydive/blob/main/README.zh-CN.md)、[Open Dev Society 的语音打断和拼写纠正](https://github.com/Open-Dev-Society/OpenSkydive/blob/main/README.md) 和 [UllrAI 的可中断操作](https://github.com/UllrAI/OpenSkydive)。


## 设计参考

[Voxt 的语音输入流程](https://www.sglang.io/blog/voxt-dictation)把部分计算提前到说话期间。Apxel 只提前加载模型，完整录音交付后再选动作。[NaivePilot 的演示报道](https://app.aitntnews.com/newDetail.html?newId=32286)和 [Skydive 介绍](https://openai.com/zh-Hans-CN/index/meet-skydive/)展示了操作中调整指令的体验。这里保留一条可编辑的旧指令，避免自动重复已完成的步骤。
