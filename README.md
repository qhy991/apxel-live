<h1 align="center"><img src="docs/assets/apxel-live.webp" width="100%" alt="Apxel Live"></h1>

<p align="center">
  <strong>用语音或文字操作 Mac。先看预览，执行中随时按 Esc 暂停。</strong>
</p>
<p align="center">
  <a href="#先试一个电脑任务">快速上手</a> ·
  <a href="docs/guide.md">操作指南</a> ·
  <a href="#权重和构建">从源码构建</a> ·
  <a href="Publisher/README.md">小红书发布</a> ·
  <a href="docs/development.md#离线自检">开发自检</a>
</p>

Apxel Live 是一款常驻 macOS 菜单栏的本地电脑助手。你可以让它在 Safari 里查找文字，也可以问它当前窗口里有什么。需要判断下一步时，MiniCPM-o 在 Mac 上读取目标窗口的截图和控件。只想知道怎么做？打开 **只引导**，由你亲手操作。

<p align="center">
  <img src="docs/assets/desktop.png" width="48%" alt="Apxel Live 电脑任务浮窗，包含连续对话、原生双工和只引导入口">
  <img src="docs/assets/sequence-review.png" width="48%" alt="Safari 查找任务的三步预览，等待用户确认">
</p>

## 先试一个电脑任务

已经安装 Live，可以直接试下面的文字指令。第一次从源码运行，请先[准备权重并构建应用](docs/development.md)。

1. 打开 Apxel Live，按 **⌃⌥J**（Control + Option + J）调出浮窗。
2. 点亮 **电脑任务**，输入 `打开计算器，显示边栏`，按回车。
3. 核对预览后点 **确认执行**。如果边栏已经打开，Live 会报告当前状态。
4. 想换成语音，按住 **⌃⌥空格** 说出目标，松开后核对预览。需要连续交谈时，点 **连续对话**。

读屏和操作控件需要在 **系统设置 → 隐私与安全性** 中为 Live 开启 **辅助功能** 和 **屏幕与系统音频录制**。只有使用语音时才需要麦克风。本机听写还需要语音识别权限。

## 还可以试什么

| 试着输入或说 | Live 会怎么做 |
| --- | --- |
| `打开 Safari，然后按下 Command+F，再输入「MiniCPM」` | 列出三步计划，按键和输入前分别请你确认。若无法核实查找框的变化，任务会停下来。 |
| `问屏幕，当前窗口里有什么？` | 用本机模型读图。在同一窗口可以接着问 `追问，第二项是什么？`。 |
| `点击「显示选项」，再点击「选择蓝色」，直到看到「已选蓝色」` | 在[练习窗口](docs/development.md#电脑任务自检)逐步定位唯一同名按钮，最后核对指定文字。 |
| `改成打开日历` | 在连续对话中暂停原任务，为新目标生成预览。已执行的操作会保留。 |

Live 支持计算器、访达、文本编辑、Safari、Chrome 等指定应用。密码框、系统对话框和部分敏感操作会触发停止。任务暂停后，切回原窗口，点 **继续任务** 重新核对。

## 选哪种语音模式

| 模式 | 适合做什么 | 语音处理 |
| --- | --- | --- |
| [按住说话](docs/guide.md#单步操作) | 偶尔发一条指令，例如打开 Google | 单步模式可把录音直接交给 MiniCPM-o，电脑任务使用本机听写 |
| [连续对话](docs/guide.md#连续对话) | 听反馈、改口、确认电脑任务 | macOS 本机听写和朗读，MiniCPM-o 负责看图与规划 |
| [原生双工](docs/guide.md#原生双工) · 实验 | 体验模型直接听说、播放时插话 | MiniCPM-o 5.5 自己判断聆听或回答，回复可手动转为电脑任务草稿 |

**日常语音控制推荐连续对话。** 在禁网环境中，我们用合成录音验证了 5.5 原生双工的语音输出、打断和恢复聆听。在 16 GB Mac 上，处理一秒音频可能需要几十秒。真人插话效果仍待验证。

## 小红书发布

已有图文包时，打开 **… → 小红书发布 → 本机预览 ZIP**。先看标题、正文、图片数量和群聊建议。预览在本机完成，不会打开 Chrome 或提交笔记。

- **自动排期** 会从次日起查找北京时间 12:00 和 20:00 的空位，每个账号每天最多两篇。AI Infra 笔记会核对 Agent4Infra 群聊。当天排满后仍可单独确认立即发布。
- **链接生成图文** 会通过 Chrome 把公开链接和制作要求发给已登录的 Gemini。访问网页和提交笔记也需要联网。

[准备 ZIP、试用语音改稿和配置发布账号](Publisher/README.md)

## 权重和构建

当前版本为 **0.13.0**，面向 Apple Silicon 和 macOS 14 及以上版本。仓库提供源码，模型权重和外部 SDK 需另行准备。

| 模型 | 推理后端 | 构建说明 |
| --- | --- | --- |
| MiniCPM-o 4.5（默认） | apxinf-metal、MLX 和本机多模态编码器 | [准备编译环境并核对权重](docs/development.md#权重和构建) |
| MiniCPM-o 5.5（可选） | 独立的 llama.cpp-omni 进程，原生语音的波形生成优先用 Metal | [在 4.5 构建中加入 5.5](docs/development.md#构建-55) |

## 参与开发

想让 Live 支持新的操作？欢迎在 [Issues](https://github.com/qhy991/apxel-live/issues) 里写下你会说的那句话、目标应用和预期结果。复现问题时请附上 macOS 版本、Mac 内存和所选模型，并遮挡截图中的私人内容。

没有模型也能验证两步点击。在 Mac 上安装 Xcode 后，从仓库根目录运行 `bash Tests/practice.sh --buttons-only`，看到 `PASS in-process AppKit` 即通过。详见[练习窗口](docs/development.md#电脑任务自检)。

桌面任务的执行逻辑在 [ComputerAgent.swift](Sources/ComputerAgent.swift)。原生语音的入口在 [NativeDialogue.swift](Sources/NativeDialogue.swift)，模型端在 [duplex.hpp](Support/Omni55/duplex.hpp)。
