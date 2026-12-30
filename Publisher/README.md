# Apxel Live 小红书发布

[项目首页](../README.md) · [预览 ZIP](#本机预览-zip) · [链接制图](#从链接制作图文) · [语音改稿](#语音改稿和确认) · [自动排期](#投递和排期) · [构建与安装](#构建与安装)

右键点 Apxel Live 菜单栏图标，或点浮窗中的 **… → 小红书发布**。第一次使用，建议先选 **本机预览 ZIP** 或 **语音发布演练**。这两个入口都不会提交笔记。

## 本机预览 ZIP

点「本机预览 ZIP…」，选择一份图文包。菜单栏显示检查、拟题和分类进度。完成后可查看标题、正文、图片数量、群聊建议和用时。关闭预览后原 ZIP 保持不变。预览的临时草稿不会进入正式发布队列，实际发布时会单独准备。

这条路径只读取本机素材。预览使用 **… → 本机模型** 中选择的 MiniCPM-o，默认是 4.5，也可选择已打包的 5.5。推理进程禁止联网。它不需要登录小红书，也不会打开 Chrome 或访问 Gemini。独立预览版也可使用。命令行返回标题、图片数、话题数、AI Infra 分类和处理秒数。

```sh
"$HOME/Applications/Apxel Live.app/Contents/MacOS/ApxelDesk" --preview-zip "/绝对路径/cards.zip"
```

## 从链接制作图文

点「链接生成小红书…」，粘贴一条公开的 HTTPS 链接，选择技术解读（`xhs-tech-canvas`）或观点分享（`xhs-opinion-canvas`）。请先确认 Chrome 登录了已安装对应 Skill 的 Gemini 账号。链接和指令会发送给 Gemini，图文由 Gemini 在云端制作。不要粘贴内网地址、私密分享链接或含登录凭证的网址。

要沿用旧稿的语气和版式，在「Gemini 会话」中粘贴原对话地址，如 `https://gemini.google.com/app/会话编号`，公开链接仍填本次文章。菜单会在这台 Mac 上记住会话。清空该栏可新建对话。指定会话时，Apxel 只在该页的空白输入框中提问，要求 Gemini 自拟一个标题，只接受本轮回答里与任务编号匹配的图文包。标题缺失或不符合要求时会停止，避免静默换题。发送后不要在该会话里插入其他问题。

- **仅生成预览** 是默认选项。检查后展示标题、正文和张数，可打开任务文件夹查看原图。独立测试版只提供这个选项。
- **生成后自动排期公开发布** 在发送链接前确认一次。图文通过检查后，直接投递原 ZIP 到现有定时队列。投递成功后，仍需查看「投递记录」确认平台是否接受排期。
- **生成后预览并确认立即发布** 在草稿生成后再确认。取消不会投递。

首次使用时，macOS 会询问辅助功能和「下载」文件夹访问权限。Chrome 需自动下载到「下载」文件夹。发送时请保持独立的 Chrome 窗口在前台。Apxel 最多等 3 分钟让已有会话载入。

新对话先尝试选择技能。指定已有会话或未找到技能菜单时，Apxel 在指令中写明 Skill 名称，要求回答注明所用 Skill。页面上的名称不能独立证明 Gemini 内部运行了该技能。等候回答时可以切换应用。出现下载提示时请切回原窗口，Apxel 核对新文件的来源和名称。等候生成最多 30 分钟。选「停止链接生成」可以停止后续投递，已经发送的消息仍会保留在 Gemini。

## 恢复链接预览

打开「小红书发布 → 恢复链接预览…」，按时间、技能、任务编号和链接选中一条任务，再点「恢复预览」。标有「本机预览」的任务会直接检查已保存的 ZIP。若要「继续下载」，请先在 Chrome 中选中原 Gemini 对话。有过发送尝试的任务也会出现在列表中，即使 Gemini 没有收到指令。请以原对话为准。

恢复只生成预览，不会重发指令。即使原先选择了自动排期，恢复也不会投递或发布。恢复不会取消此前已提交的笔记。

每个任务位于 `~/Apxel/链接预览/<任务编号>/`，与「待发布」隔离。链接保存在 `request.json`，已匹配的会话路径保存在 `thread.txt`。以下命令也只制作预览。

```sh
app="$HOME/Applications/Apxel Live.app"
open -n -g -W "$app" --args --preview-link "$url" xhs-tech-canvas
open -n -g -W "$app" --args --preview-link "$url" xhs-tech-canvas --thread "$thread"
open -n -g -W "$app" --args --resume-link "$job_id"
```

上面的 `url` 为目标文章地址，`thread` 为已登录的 Gemini 对话地址，`job_id` 为任务目录名。前两条命令分别在新会话和原会话发出请求，按需选择一条。命令行不会读取或修改菜单里记住的会话。使用独立预览版时把应用名改成 `Apxel Preview.app`。

## 语音改稿和确认

先在「小红书发布 → 语音发布演练…」选择 ZIP。演练只在本机做预览，已发布过的包也能练习。点击「完成演练」或说出当次确认口令都不会打开 Chrome。正式发布前，在浮窗的「… → 本机模型」里选好模型。

1. 按住 **⌃⌥空格** 说「把最新一篇小红书发出去」。也可在浮窗输入「立即发布最新一篇」，再点「开启语音」。本次只处理开始时选中的文件。
2. 看到「聆听中」后可以说「等一下，标题里加上 MiniCPM」「标题改成模型怎么边听边说」「暂停」「继续」「取消」或「进度」。改题后重新核对 AI Infra 分类。过长时请直接给出 20 字以内的新标题。输入框也接受同样的指令。
3. 核对封面、正文、标题、图片数和群聊。等播报结束后说「确认发布」加本次显示的两位数字，或点「立即公开发布」。每次更改和恢复都要重新确认。单说「继续」不会发布。确认前按 Esc 可取消，隐藏面板会暂停并关闭语音。
4. 确认后停止听取改令。请留出 Chrome 前台，提交期间无法撤回。只有账号、ZIP、图文与分类仍相符才会交接，发布结果以提交标记和笔记管理页核对为准。回执不明确时先查笔记管理，避免重复发送。

首句需要 macOS 本机中文听写来识别发布意图。单步模式开启「MiniCPM-o 直接听取录音」时，当前模型还会根据录音核对操作选项。电脑任务模式使用听写文本。准备期间的插话和播报使用本机听写、语音处理与朗读。5.5 尚未用原生全双工控制发布。连续五分钟没有有效指令会关闭监听，已显示的确认会过期。没有麦克风或语音识别权限时可以改用文字和按钮。

## 立即发布

点「立即发布最新一篇」会查找「下载」中按修改时间最新的 `*_cards.zip`。找不到或最新时间并列时可手动选择。要指定其他文件，点「选择 ZIP 立即发布…」。Live 会先核对提交记录。即使当天已排满两篇，仍可立即发布其他笔记，已有排期不变。核对弹窗中的文件名，点「立即公开发布」即授权使用已配置的账号提交。取消不会入队。

确认后，菜单栏每秒更新当前阶段和累计用时。进度取自本次素材对应的草稿与回执，短步骤可能一闪而过。最终结果以提交标记和笔记管理回读为准。如果确认后账号或压缩包内容变了、已经跨日或无法核实定时开关已关闭，本次操作会停止。立即发布不会自动重试或转为定时任务。原 ZIP 留在原处。即使同一篇仍在「待核对」，也应先检查「投递记录」和小红书笔记管理，避免重复提交。

## 投递和排期

选择「投递 ZIP 自动排期…」，选定一份 ZIP 并确认，即授权 Apxel 用已配置的账号公开定时发布这篇笔记。手动把 ZIP 放进 `~/Apxel/待发布` 也会授权提交。常驻服务不会监控「下载」文件夹。

一个 ZIP 放 1 至 18 张从 01 起连续编号的 PNG 或 JPEG 卡片，首图为封面。再附一份 UTF-8 文案，可用「标题」「正文」「话题」分段。多个文本文件时请把要用的文案命名为 `copywriting.txt`。

正文含话题最多 1000 个 UTF-16 单元。超限时会提示实际长度，程序会保留原文并停止。请把首评备选和编辑备注放在 ZIP 外。

合格的作者原题和已有草稿会保留。缺少合格标题时，所选的本机 MiniCPM-o 结合封面、原题和正文开头，先针对一个具体细节写一句问句。ZIP 文件名不决定标题开头。

Apxel 会把比较问句里的「能碾压」「能干掉」等说法改成「能超过」，再核对长度（最多 20 个 UTF-16 单元）、原文中的专名、数字和主题词。程序跳过章节名、部分夸张说法和缺少依据的亲测表述。首轮没通过或模型回答过长时，再试两个短问句。仍无合格标题就停止。词语匹配无法判断整句话是否属实。需要指定标题时，请在 ZIP 文案中写明。

拟题与分类复用一个本机模型进程。进入 Chrome 后，Apxel 根据页面控件和已确认的发布方式选择图文入口与提交按钮，不再为这两步加载模型。若无法确定唯一入口，程序会停止。点击提交前会再次读取页面并核对按钮。

- 登录 Mac 后，服务在投递箱变化时启动，每分钟也检查一次。队列依次运行。Mac 需要解锁，Chrome 需要登录指定账号。处理时请勿切换窗口。Apxel 会使用并清空本次粘贴的剪贴板内容，原剪贴板不会恢复。
- Apxel 从次日开始查找未来七天内北京时间 12:00 或 20:00 的空位，每个账号每天最多两篇。没有空位就留在投递箱。管理页只显示日期、无法与本机记录按时间匹配时，会保守地多算一次。Apxel 只能核对本机记录和管理页可见的时间，无法阻止其他设备另行发帖。
- 所选的本机 MiniCPM-o 根据标题和正文判断是否与 AI Infra 相关。相关笔记必须在创作页选中同名的 Agent4Infra 群聊。程序会在提交前重新核对账号、标题、正文、图片、公开可见、群聊和定时时间。任何一项未通过都会停止。
- 只有小红书接受定时任务后，才由平台负责到点发送。移动本地 ZIP 不能取消平台已接受的任务。如需更改，先去小红书的笔记管理查看。

## 查看结果

打开 `~/Apxel/投递记录.txt`。定时队列将平台已接受的材料移到「已排期」，需要处理的材料移到「待核对」。如已尝试提交，程序禁止自动重发。只在确认未提交且已排除问题后，再把材料移回「待发布」。

本机任务在 `~/Library/Application Support/Apxel Publisher/Jobs/`。文件夹包含图片、草稿、分类结果和 `receipt.json`，请妥善保管。每次点击前独占写入与压缩包摘要对应的 `.submitted` 标记。即使运行中断，也会保留该时段。不要删除标记或重新打包绕过检查。

| 回执状态 | 含义 |
| --- | --- |
| prepared / waiting_unlock / waiting_slot | 等待运行、解锁或可用时段 |
| awaiting_accessibility / starting_browser | 等待辅助功能授权或正在打开 Chrome |
| choosing_images / uploading / configuring | 正在选图、填写文案或配置定时和群聊 |
| checking_preview / verified | 核对预览或已核对，尚无平台回执 |
| submitting | 可能已提交。先检查笔记管理，禁止重发 |
| accepted | 看到了平台成功回执 |
| listed | 成功后在管理页找到唯一同名笔记，未核实列表中的具体时刻 |
| scheduled | 在管理页核对到同名笔记和预约时间 |

以上状态都不保证平台审核通过或已公开可读。

## 修改已排期笔记的标题

先为指定的原发布任务拟题。该命令仅在本机读取「已排期」中的原 ZIP 和发布回执，把改题建议写入该任务的 `title-revision.json`。

```sh
app="$HOME/Applications/Apxel Live.app"
jobs="$HOME/Library/Application Support/Apxel Publisher/Jobs"
/usr/bin/python3 -I "$app/Contents/Resources/inbox.py" --propose-title "$job"
```

`job` 为任务目录名，`account` 为原发布账号。以下命令会打开笔记管理并实际修改标题。编辑器必须能核对原题、正文、图片数、可见范围、预约时间和群聊。保存前将状态改为 `saving`，管理页只剩唯一新标题时记录 `listed`。保存结果不确定时，重复执行只会查验管理页。原发布回执、图片和发布次数保持不变。

```sh
/usr/bin/open -n -g -W "$app" --args --revise-title "$jobs/$job" "$account"
```

## 构建与安装

使用 [Live 的构建环境](../docs/development.md#权重和构建)。推理进程在禁网沙盒里运行，浏览器通过 macOS 辅助功能与小红书创作服务平台交互。以下命令从仓库根目录运行。

```sh
bash build.sh
swiftc -parse-as-library Publisher/TitleSource.swift Publisher/Tests/TitleSourceChecks.swift -o build/title-checks
build/title-checks
swiftc -parse-as-library Sources/Inference.swift Publisher/CalendarPlan.swift Publisher/ComposerActions.swift Publisher/Tests/ComposerActionChecks.swift -o build/action-checks
build/action-checks
swiftc -parse-as-library Sources/PublishingProgress.swift Publisher/Tests/PublishingProgressChecks.swift -o build/progress-checks
build/progress-checks
swiftc -parse-as-library Sources/Inference.swift Publisher/GeminiDownload.swift Publisher/Tests/GeminiDownloadChecks.swift -o build/download-checks
build/download-checks
swiftc -parse-as-library Sources/Inference.swift Publisher/GeminiTurn.swift Tests/GeminiTurnTests.swift -o build/turn-checks
build/turn-checks
/usr/bin/python3 -I Publisher/check_link.py
/usr/bin/python3 -I Publisher/check_prepare.py
/usr/bin/python3 -I Publisher/check_immediate.py
```

将 `build/release.noindex/Apxel Live.app` 安装在 `~/Applications/`。更新临时签名后，macOS 可能要求重新开启这个应用的辅助功能权限。以下命令会启用登录后自动处理，并开始提交投递箱中已有的 ZIP。已有队列继续使用原服务标签和任务目录，以便沿用历史回执与每日配额。

```sh
/usr/bin/python3 -I "$HOME/Applications/Apxel Live.app/Contents/Resources/inbox.py" --install '创作平台上的完整账号名'
```

暂停服务前请先等当前任务完成。暂停后，重新执行上面的安装命令恢复。若要长期停用，还需将对应的 plist 移出 LaunchAgents 文件夹。

```sh
launchctl bootout "gui/$(id -u)/com.apxel.Desk.Publisher.Queue"
```

手动单篇入口为 `Publisher/publish.sh /绝对路径/cards.zip '完整账号名'`，执行相同的定时核验。只准备材料时用 `Publisher/stage.sh`，参数相同，不会打开 Chrome。
