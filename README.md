# Apxel Voice Local

打开 `~/Applications/Apxel Voice Local.app`，按 **⌃⌥L** 唤起「Apxel Voice · 本机」。标题下方显示 **MiniCPM-o 4.5 · apxinf-metal**。本版只运行本机推理。缺少本机推理组件或权重时会报错，不会转发到其他机器。另行安装的旧版「Apxel Voice」及其 ⌃⌥V 快捷键仍指向旧版本。

## 开始使用

1. 点麦克风，允许访问麦克风。说「请帮我打开计算器」，再点 ✓。单条录音最长 12 秒。
2. 查看操作卡，点缩略图可放大。点**本机推理**后，MiniCPM-o 会处理录音和操作卡。首次使用要加载权重，等待期间可以按 Esc 停止。
3. 核对模型建议，点**确认执行**。浮窗会检查计算器是否已在前台。打开应用无需辅助功能权限。
4. 若需读控件、点击或输入，点**去授权**。在「系统设置 → 隐私与安全性 → 设备控制和数据访问」（部分系统叫「辅助功能」）中开启 **Apxel Voice Local**。切回计算器并刷新目标。说「点击显示边栏」，核对高亮后执行。再说「点击隐藏边栏」可恢复。
5. 需要用本机听写生成精确算式、输入文字或识别停止口令时，允许语音识别并准备好设备端中文听写资源。即使没有听写结果，模型仍可以直接从原始录音选择应用或可用按钮。

每次预览有效 60 秒。点**取消**、**停止**或按 **Esc** 可放弃后续步骤，连按两次 Esc 隐藏浮窗。开启「执行期间在本机听取停止口令」后，浮窗显示监听提示时可说「停一下」。已经执行的操作会保留。

## 多步任务

- 试说「打开计算器，然后标出显示边栏」。启动应用后会重新读取窗口，再请求模型定位控件。标注保留 45 秒，可继续说「点击它」。点击前需单独确认。
- 试说「打开计算器，帮我算一下 128 乘以 36，再把结果告诉我」。程序把听写的算式放入候选列表。模型选中后，核对七个按键并确认一次。请从空白计算器开始，程序不会自动清空已有输入。只在等号后的显示值发生变化且与本地验算一致时报告结果。支持两个 0 至 9999 的整数和一个四则运算符。点扬声器可开启朗读。
- 默认不采集屏幕。导入图片、框选区域或启用「跟随目标窗口」后，直接语音模式会将一帧画面附在操作卡下方。框选与跟随需要录屏权限。跟随时约每秒在本机刷新，切换应用即停止。
- 关闭「MiniCPM-o 直接听取录音」可切到本机听写。输入问题或附图提问也使用本机 MiniCPM-o。新文稿保存在 `~/Documents/Apxel Desk/`。向已有输入框插入文字会替换当前选区。

## 本地运行结构

Swift 只启动应用内的工作程序。语音和图片通过本机管道进入同一会话。录音采用 16 kHz 单声道 PCM。每条语音末尾加入固定的操作编号提示。本机临时目录中的音频和图像在正常处理结束后删除。每个请求的 KV 独立，权重在会话内复用。客户端空闲 90 秒释放进程。另一实例不能同时加载同一套模型。

- **语言模型**由 `Brain/src/weights.rs` 和 `decode.rs` 使用 apxinf-metal 的 apxinf-mlx 在 Metal 上执行。逐矩阵加载 36 层 Qwen3 主干的 Q4_K_M 权重。Q4_K 重排为 32 元素分组的 4-bit 矩阵，Q6_K 保留 16 元素分组尺度。最后一个位置投影到完整词表，再用贪心解码产生 token。
- **多模态输入**使用本地 libomni 编码 F16 音频与视觉特征。llama 模型以 vocab_only 打开，只提供分词与词表。应用不创建第二个语言模型上下文。
- **操作边界**为本机枚举的至多 32 个候选项。只接收合法操作编号，0 表示取消。目标冲突、过期或无效响应会停止。网页控件仅可查看和标注。菜单另有用户主动选择的本机 Qwen3 问答模式，不能执行桌面操作。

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

本机已有构建环境。重新打包时，在项目根目录运行 `bash build.sh`，产物是 `build/Apxel Voice Local.app`。应用依赖 macOS 的 `/usr/bin/python3` 和外部权重目录。辅助功能授权与签名绑定，重新签名可能需要再次授权。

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

## 离线自检

下列命令在独立禁网沙盒下运行。语音自检用合成录音和固定听写提示，自动确认打开计算器，在附有冲突编号的图片上选中日历后取消，验证拒绝指令及七步算式预览。测试不录制真人声音，不按数字键。请逐项检查结果末尾的 PASS。

```sh
bash Support/voice_samples.sh build/offline/samples
cd build/offline
bin="$HOME/Applications/Apxel Voice Local.app/Contents/MacOS/ApxelDesk"
policy='(version 1)(allow default)(deny network*)'
/usr/bin/sandbox-exec -p "$policy" "$bin" --check-voice "$PWD/samples"
/usr/bin/sandbox-exec -p "$policy" "$bin" --check-image "$HOME/Research/minicpm-o/catalog.png"
```

安装版获得辅助功能权限后，可以另外运行 `--check-voice-ax` 并传入同一录音目录。它会真实点击计算器边栏开关两次并检查是否恢复。

## 独立发布组件

[Apxel Publisher](Publisher/README.md) 用本机模型和 Chrome 处理指定的图文压缩包。它使用单独的辅助功能授权，原浮窗的快捷键和权限保持不变。
