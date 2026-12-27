# Apxel Live

打开 `~/Applications/Apxel Live.app` 后，应用驻留菜单栏。按 **⌃⌥J** 或点击菜单栏的波形图标显示或隐藏浮窗。首次显示在右下角。拖动左侧六个点、图标或标题即可移动，重启后保留位置。收起后点击波形、状态或箭头展开，点 **×** 隐藏。右键菜单栏图标可选「移到右下角」。

按住 **⌃⌥空格** 说「打开 Google」，松手后等待本机 MiniCPM-o 4.5 给出建议。核对网址，再点**确认执行**。说「打开谷歌浏览器」只打开 Chrome。说「用 Chrome 打开 Google」会请求访问固定的 Google 首页。模型不能指定任意网址。前台出现 Chrome 不能证明网页已加载。

Apxel Live 首次录音需要允许麦克风，系统弹框出现时可先松手，授权后重新按住。仅当实际开始录音时，按住说话模式才预加载权重。推理只在本机运行。缺少推理组件或权重时会报错。

## 电脑任务

先将目标窗口放到前台，按 **⌃⌥J**，点亮 **电脑任务**。输入目标或按住 **⌃⌥空格** 说话。核对目标应用和任务后，点 **确认执行**。首次操作需要在「系统设置 → 隐私与安全性」中给 `~/Applications/Apxel Live.app` 开启辅助功能和屏幕与系统音频录制。其他 Apxel 版本的授权相互独立。

- 简单指令可以试「打开计算器」「向下滚动一页」和「按下 Command+F」。明确的启动和翻页、查找等按键走本机解析。按键会再次预览，按下后界面如果没有可见变化，任务会暂停。
- 多步目标可写「点击『显示选项』，再点击『选择蓝色』，直到看到「已选蓝色」」。末尾的 `直到看到「…」` 指定必须出现的结果原文。省略时由模型提出结果，程序在窗口标题、控件文字或本地 OCR 中核对。文字出现只证明界面有这段文字，无法证明外部服务已完成操作。
- MiniCPM-o 每轮看到前台目标窗口的截图、控件和最近的操作结果。黑底数字标注候选位置。Apxel 每次只执行一步，然后重新观察。普通可按控件、滚动、悬停可以自动执行。位置点击、双击、拖动、输入和按键需要逐步确认。放大预览核对红圈，避免浮窗挡住落点。文字写入需要已聚焦的普通输入框，会替换选区。
- 按 **Esc**、点 **暂停** 或接管鼠标可打断执行。回到原应用，点 **继续任务** 再确认。暂停不会撤销之前的操作。切换模式、清空或退出会清除进度。最多观察 18 轮，连续三次无法确认进展会暂停。
- 电脑任务的语音由 macOS 在本机听写，需允许麦克风和语音识别。按住快捷键实际开始录音后，程序在后台预加载 MiniCPM-o。此时尚未读取目标窗口。菜单开启「执行期间在本机听取停止或改令」且显示监听提示时，可说「停一下」或「改成打开计算器」。改令会暂停旧目标并重新预览。没有本机中文听写资源时可输入文字。

支持计算器、文本编辑、访达、Chrome、Safari 等指定应用。识别到密码框、系统对话框、终端以及提交、删除等敏感控件会停止。网页和画面识别可能出错，请核对预览。联网浏览网页仍走浏览器的网络连接。小红书发布使用下方的专用确认流程。

## 单步模式的改口和取消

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

语音和图片通过本机管道进入应用内的工作程序。单步直接语音采用 16 kHz 单声道 PCM，录音末尾加入操作编号提示。本机临时目录中的音频和图像在正常处理结束后删除。权重在会话内复用。客户端空闲 90 秒或收到严重内存压力通知时释放模型。另一实例不能同时加载同一套模型。

电脑任务对同一帧的目标文字核验和位置标注共用一次 OCR。点名的按钮唯一、控件少且文字已匹配时，或者画面仅识别出少量大图标时，程序可以把模型输入缩到一块视觉图像的像素预算。点击位置和用户确认预览仍依据原始画面。缩图只接受符合候选范围的编号点击，其他动作需要重新读取完整画面。重名、密集界面和重试时保留原始分辨率。

工作进程只保留上一帧。标注 JPEG 完全一致时直接复用全部投影，最多 512 行的视觉前缀逐项比对浮点位模式后可复用各层 KV。JPEG 变化时清空旧视觉 KV，重新预处理整张图。仅复用同一位置、尺寸和归一化数据逐字节一致的视觉分块。问题、操作记录和生成内容每次重新处理。普通图片或直接语音请求会清除视觉缓存。

- **语言模型**由 `Brain/src/weights.rs` 和 `decode.rs` 使用 apxinf-metal 的 apxinf-mlx 在 Metal 上执行。逐矩阵加载 36 层 Qwen3 主干的 Q4_K_M 权重。Q4_K 重排为 32 元素分组的 4-bit 矩阵，Q6_K 保留 16 元素分组尺度。最后一个位置投影到完整词表，再用贪心解码产生 token。
- **多模态输入**使用本地 libomni 编码 F16 音频与视觉特征。llama 模型以 vocab_only 打开，只提供分词与词表。应用不创建第二个语言模型上下文。
- **单步模式**枚举至多 32 个候选项。短语音菜单在不带截图、最多 16 个选项时按需缩小至单张视觉分块的像素预算。附有用户画面时继续使用原尺寸。只接收合法操作编号，0 表示取消。目标冲突、过期或无效响应会停止。单步模式下网页控件仅可查看和标注。菜单另有用户主动选择的本机 Qwen3 问答模式，不能执行桌面操作。

## 电脑任务自检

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

要试用 MiniCPM-o 解码器的权重直读，请先确认 `Brain/apxinf` 指向提供 `apxinf_mlx::Array::from_file_at` 的版本，再运行 `APXEL_MLX_FILE_READ=1 bash build.sh`。这个构建选项只影响 GGUF 权重加载，省去每个张量的临时缓冲区和一次复制。缺少接口会编译失败，读取出错会中止加载。成功时 `desk-voice-engine` 在标准错误中输出 `mlx-file-read tensors=399 bytes=…`。默认构建仍使用原加载方式。

## 离线自检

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

安装版获得辅助功能权限后，可以另外运行 `--check-voice-ax` 并传入同一录音目录。它会真实点击计算器边栏开关两次并检查是否恢复。

## 小红书发布

右键菜单栏波形图标，或点浮窗的「…」，打开「小红书发布」。

- **链接生成小红书…** 把公开 HTTPS 链接和制作要求发给 Chrome 中登录的 Gemini。选技术解读或观点分享，默认仅生成本机预览。只有在正式版中明确选择并确认后才会自动排期或立即发布。详见[链接预览与恢复](Publisher/README.md#从链接制作图文)。
- **恢复链接预览…** 选择一条已保存的任务，从本机 ZIP 打开预览，或在原 Gemini 对话中继续下载。[恢复](Publisher/README.md#恢复链接预览)不会重发指令、排期或发布。
- **立即发布最新一篇** 选中「下载」里修改时间最新的 `*_cards.zip`。也可以按住 **⌃⌥空格** 说「把下载目录下最新的一篇博客立即发布到小红书」，或在浮窗输入「立即发布最新一篇」。语音口令需要本机听写。
- **选择 ZIP 立即发布…** 可指定其他 ZIP。核对文件名并点「立即公开发布」才会开始提交。原文件留在原处，不会自动排期。
- **投递 ZIP 自动排期…** 从次日开始找空位。手动放进 `~/Apxel/待发布` 也会授权公开定时发布。后台队列不扫描「下载」。

自动排期按北京时间每个账号每天最多两篇。立即发布不受此限制，也不会改动已有排期。两种方式都会拦截重复提交，AI Infra 笔记需关联 Agent4Infra 群聊。保持 Mac 解锁，在 Chrome 登录配置的账号，提交期间避免切换窗口。可在同一菜单查看投递记录。详见[配置、回执和暂停方式](Publisher/README.md)。

## 设计参考

[Voxt 的语音输入流程](https://www.sglang.io/blog/voxt-dictation)把部分计算提前到说话期间。Apxel 只提前加载模型，完整录音交付后再选动作。[NaivePilot 的演示报道](https://app.aitntnews.com/newDetail.html?newId=32286)和 [Skydive 介绍](https://openai.com/zh-Hans-CN/index/meet-skydive/)展示了操作中调整指令的体验。这里保留一条可编辑的旧指令，避免自动重复已完成的步骤。
