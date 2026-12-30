import AppKit
import SwiftUI

@MainActor
struct PanelView: View {
    @ObservedObject var desk: Desk
    @FocusState private var editing: Bool
    @State private var showCard = false

    private var working: Bool {
        [.listening, .observing, .thinking, .executing, .speaking].contains(desk.phase)
    }

    private var hasResult: Bool {
        desk.phase != .idle || !desk.title.isEmpty || !desk.message.isEmpty || !desk.suggestions.isEmpty
    }

    private var tint: Color {
        switch desk.phase {
        case .failed: return Ink.coral
        case .review, .question: return Ink.gold
        default: return Ink.mint
        }
    }

    private var phaseName: String {
        switch desk.phase {
        case .idle: return hasResult ? "结果" : "待命"
        case .listening: return "正在聆听"
        case .observing: return "正在查看"
        case .thinking: return "正在思考"
        case .review: return desk.needsRecheck ? "等待核对" : (desk.guideOnly ? "只引导 · 等待你操作" : "等待确认")
        case .question: return "等待补充"
        case .executing: return desk.guideOnly ? "正在观察" : "正在执行"
        case .speaking: return "正在朗读"
        case .failed: return "未能完成"
        }
    }

    var body: some View {
        Group {
            if let post = desk.post {
                PostPanel(post:post)
            } else if let native = desk.native {
                NativePanel(desk:desk,session:native)
            } else if desk.expanded {
                expanded
            } else {
                compact
            }
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .font(.system(size: 13))
        .foregroundStyle(Ink.cream)
        .background {
            ZStack {
                Ink.graphite
                RadialGradient(colors: [Ink.mint.opacity(0.09), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 235)
            }
        }
        .clipShape(silhouette)
        .overlay {
            silhouette.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.23), .white.opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1
            ).allowsHitTesting(false)
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: desk.expanded, initial: true) { _, expanded in editing = expanded }
        .onChange(of: desk.focusTick) { editing = desk.expanded }
        .onChange(of: desk.phase) { old, _ in
            if old == .listening { editing = desk.expanded }
        }
    }

    private var silhouette: RoundedRectangle {
        RoundedRectangle(cornerRadius: desk.expanded ? 23 : 30, style: .continuous)
    }

    private var dragHandle: some View {
        HStack(spacing: 8) {
            VStack(spacing: 3) {
                ForEach(0..<3) { _ in
                    HStack(spacing: 3) {
                        Circle()
                        Circle()
                    }
                    .frame(width: 9, height: 3)
                }
            }
            .foregroundStyle(Ink.muted)
            .accessibilityHidden(true)
            Mark()
            VStack(alignment: .leading, spacing: 2) {
                Text(Desk.panelTitle)
                    .font(.system(size: desk.expanded ? 16 : 15, weight: .semibold))
                    .fixedSize()
                if desk.expanded {
                    Text(verbatim: desk.watching ? "跟随中 · 本机" : desk.model)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Ink.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .truncationMode(.middle)
                }
            }
            if desk.expanded { Spacer(minLength: 0) }
        }
        .frame(maxHeight: desk.expanded ? nil : .infinity)
        .overlay { PanelDragArea() }
        .help(desk.expanded ? "拖动以移动面板\n\(desk.model)" : "拖动以移动面板")
    }

    private var compact: some View {
        HStack(spacing: 8) {
            dragHandle
            Button(action: desk.toggleSize) {
                HStack(spacing: 10) {
                    wave.frame(minWidth: 56, maxWidth: 135).frame(height: 32)
                    Text(desk.watching ? "正在跟随" : (desk.phase == .idle && !desk.title.isEmpty ? desk.title : phaseName))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").foregroundStyle(Ink.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("展开 " + Desk.panelTitle)
            if desk.phase == .listening { microphone }
            if working || desk.phase == .review || desk.phase == .question || desk.watching { stop }
            icon("xmark", "隐藏面板", action: desk.hide)
        }
        .padding(.leading, 16)
        .padding(.trailing, 13)
        .frame(height: 56)
    }

    private var expanded: some View {
        VStack(spacing: 16) {
            header
            if let warning = desk.shortcutWarning {
                HStack {
                    Label(warning, systemImage:"keyboard").foregroundStyle(Ink.gold)
                    Spacer()
                    icon("xmark", "关闭快捷键提示") { desk.shortcutWarning = nil }
                }
                .font(.system(size:12))
            }
            if let dialogue = desk.dialogue { DialogueStrip(desk:desk,session:dialogue) }
            if hasResult { result } else { welcome }
            if desk.canResumeComputer && desk.prompt.isEmpty {
                Button(action:desk.resumeComputer) {
                    HStack(spacing:8) {
                        Label("继续任务", systemImage:"play.fill").foregroundStyle(Ink.mint)
                        Spacer()
                        Text("重新核对窗口和进度").foregroundStyle(Ink.muted)
                        Image(systemName:"chevron.right").font(.system(size:10))
                    }
                    .font(.system(size:12.5))
                    .padding(.horizontal,11)
                    .frame(height:34)
                }
                .buttonStyle(DeskButton(.chip))
            }
            if let command = desk.interruptedCommand, desk.prompt.isEmpty, desk.phase != .listening {
                Button(action: desk.recallCommand) {
                    HStack(spacing: 8) {
                        Label("取回指令", systemImage: "arrow.uturn.backward").foregroundStyle(Ink.mint)
                        Text(verbatim: command).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                }
                .buttonStyle(DeskButton(.chip))
                .help("只将中断的文字放回输入框。已完成的步骤不会撤销。")
            }
            composer
            if !desk.access && !desk.localChat {
                HStack(spacing: 7) {
                    Image(systemName: "lock").foregroundStyle(Ink.muted)
                    Text("读取和操作控件需要开启辅助功能")
                        .foregroundStyle(Ink.muted)
                    Spacer()
                    Button(action: desk.permission) {
                        Text("去授权").foregroundStyle(Ink.mint)
                            .padding(.horizontal, 7).frame(height: 23)
                    }
                    .buttonStyle(DeskButton(.subtle))
                    .help("打开系统设置中的辅助功能权限")
                }
                .font(.system(size: 12))
                .padding(.horizontal, 4)
            }
        }
        .padding(18)
    }

    private var header: some View {
        HStack(spacing: 4) {
            dragHandle
            if !desk.localChat {
                Button(action:desk.toggleComputerMode) {
                    Label(desk.guideOnly ? "只引导" : "电脑任务", systemImage:desk.guideOnly ? "map" : "cursorarrow.motionlines")
                        .font(.system(size:12,weight:.semibold))
                        .padding(.horizontal,9)
                        .frame(height:28)
                }
                .buttonStyle(DeskButton(desk.computerMode ? .primary : .chip))
                .disabled(working || desk.phase == .review || desk.phase == .question)
                .accessibilityValue(desk.computerMode ? "已开启" : "已关闭")
                .help(desk.computerMode ? "退出电脑任务并清除进度" : "连续观察和操作前台窗口")
            }
            if desk.dialogue == nil {
                icon(desk.speak ? "speaker.wave.2.fill" : "speaker.slash",
                 desk.speak ? "关闭自动朗读" : "开启自动朗读",
                 color: desk.speak ? Ink.mint : Ink.muted) { desk.speak.toggle() }
            }
            Menu {
                Menu("小红书发布", systemImage: "paperplane") {
                    ForEach(PublishingMenu.items, id: \.title) { entry in
                        Button(entry.title, systemImage: entry.icon, action: entry.run)
                    }
                }
                .disabled(desk.guideOnly || desk.dialogue != nil)
                Divider()
                if !desk.computerMode {
                    Button(desk.watching ? "停止跟随窗口" : "跟随目标窗口", systemImage: "rectangle.dashed.badge.record", action: desk.toggleWatch)
                        .disabled(working || desk.phase == .review)
                    if !desk.localChat {
                        Toggle("MiniCPM-o 直接听取录音", isOn:$desk.directVoice)
                            .disabled(working || desk.phase == .review)
                    }
                }
                if !desk.localChat {
                    Menu("本机模型 · \(desk.miniProfile.name)") {
                        ForEach(MiniCPMProfile.allCases, id: \.self) { profile in
                            Button(profile.label, systemImage: desk.miniProfile == profile ? "checkmark" : "cpu") {
                                desk.selectProfile(profile)
                            }
                        }
                    }
                    .disabled(!desk.canSelectProfile)
                    .help("用于电脑操作、看图、语音和新的发布推理。结束任务后可切换或重新检查。")
                    if desk.miniProfile == .v45 && Inference.supportsLayerStreaming {
                        Toggle("MiniCPM 低内存模式", isOn: $desk.lowMemoryMode)
                            .disabled(!desk.canChangeLowMemoryMode)
                            .help("关闭预加载，按需分层读取模型。重复读盘会让推理变慢。")
                    }
                    Toggle(desk.computerMode ? "执行期间在本机听取停止或改令" : "执行期间在本机听取停止口令", isOn:$desk.stopByVoice)
                        .disabled(working || desk.phase == .review || desk.dialogue != nil || (!desk.computerMode && !desk.directVoice))
                    Divider()
                }
                Button(desk.localChat ? "切到 \(desk.miniProfile.name) 操作电脑" : "切到本机 Qwen3 问答", action: desk.switchMode)
                    .disabled(working || desk.phase == .review || desk.phase == .question)
                Button("清空对话", systemImage: "trash", action: desk.clear)
                    .disabled(working || desk.phase == .review)
                Divider()
                Button("退出 " + Desk.panelTitle, systemImage: "power", action: desk.quit)
            } label: {
                Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(Ink.muted)
            .accessibilityLabel("更多操作")
            .help("跟随窗口、MiniCPM-o 看图、清空和退出")
            icon("chevron.up", "收起面板", action: desk.toggleSize)
            icon("xmark", "隐藏面板", action: desk.hide)
        }
    }

    private var voiceHint: String {
        if desk.dialogue != nil { return "直接说出目标。播报结束后说「确认执行」，也可以说「改成…」。" }
        if desk.guideOnly { return "说出或输入目标。每次只看一步提示，自己动手，再点「重新观察」。" }
        if desk.computerMode {
            return desk.holdShortcutAvailable ? "按住 ⌃⌥空格本机听写，或输入目标。确认后分步执行。" : "点麦克风本机听写，或输入目标。确认后分步执行。"
        }
        if !desk.directVoice { return "本机听写，确认后处理文字和选定画面" }
        if desk.holdShortcutAvailable { return "按住 ⌃⌥空格说话，松开推理。点麦克风可先预览。" }
        return "点麦克风录音，确认后交给 MiniCPM-o"
    }

    private var welcome: some View {
        VStack(spacing: 12) {
            wave.frame(width: 316, height: 60)
                .accessibilityHidden(true)
            Text(desk.computerMode ? "想在电脑上完成什么？" :
                    (desk.localChat ? "想问点什么？" : (desk.directVoice ? "说出要做的事" : "想让我帮你做什么？")))
                .font(.system(size: 19, weight: .medium))
            if !desk.localChat {
                Text(voiceHint).font(.system(size:12)).foregroundStyle(Ink.muted)
            }
            HStack(spacing: 8) {
                if desk.localChat {
                    example("怎样整理会议记录？", "square.and.pencil")
                } else if desk.computerMode {
                    example("打开计算器，显示边栏", "sidebar.left")
                    example("向下滚动一页", "arrow.down")
                } else {
                    example("打开计算器", "plus.forwardslash.minus")
                    if desk.access { example("128 × 36", "number") }
                    else { example("打开日历", "calendar") }
                    if desk.access { example("解释这个窗口", "macwindow") }
                    else { example("打开 Google", "globe") }
                }
            }
            .padding(.top, 3)
        }
        .padding(.vertical, 5)
    }

    private func example(_ input: String, _ symbol: String) -> some View {
        Button { desk.example(input) } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(Ink.mint)
                Text(input)
            }
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 11)
            .frame(height: 31)
        }
        .buttonStyle(DeskButton(.chip))
    }

    private var wave: some View {
        VoiceRibbon(phase: desk.phase, level: desk.listeningLevel)
            .accessibilityHidden(true)
    }

    private var result: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if working {
                    wave.frame(width: 78, height: 26)
                } else {
                    Image(systemName: desk.phase == .failed ? "exclamationmark.circle" :
                            (desk.phase == .review ? "hand.raised" : "text.bubble"))
                        .foregroundStyle(tint)
                }
                Text(verbatim: desk.title.isEmpty ? phaseName : desk.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(2)
                    .help(desk.title.isEmpty ? phaseName : desk.title)
                Spacer(minLength: 0)
                if working || desk.watching || desk.phase == .question { stop }
            }
            if desk.listeningForStop {
                Label(desk.computerMode ? "本机监听中 · 说「停一下」或「改成…」 · Esc 暂停" :
                        "本机正在监听「停一下」 · Esc 也可停止", systemImage:"waveform")
                    .font(.system(size:12)).foregroundStyle(Ink.mint)
            }
            if let image = desk.voicePreview {
                Button { showCard = true } label: {
                    Image(nsImage:image).resizable().scaledToFit()
                        .frame(maxWidth:.infinity,maxHeight:146)
                        .clipShape(RoundedRectangle(cornerRadius:7))
                        .overlay(alignment:.bottomTrailing) {
                            Image(systemName:"plus.magnifyingglass").padding(5)
                                .background(.black.opacity(0.75), in:Circle())
                        }
                }
                .buttonStyle(.plain)
                .help("放大查看画面和操作卡")
                .accessibilityLabel(desk.computerMode ? "放大查看目标窗口" : "放大查看本次操作卡")
                .popover(isPresented:$showCard) {
                    ScrollView { Image(nsImage:image).resizable().scaledToFit() }
                        .frame(width:min(image.size.width,660),height:min(image.size.height,520))
                }
                .onDisappear { showCard = false }
            }
            if !desk.message.isEmpty || !desk.suggestions.isEmpty {
                ViewThatFits(in: .vertical) {
                    details.fixedSize(horizontal: false, vertical: true)
                    ScrollView { details.padding(.trailing, 6) }
                }
                .frame(maxHeight: desk.voicePreview == nil ? 186 : 102)
            }
            if desk.phase == .review {
                let reviewID = desk.reviewID
                HStack(spacing: 8) {
                    Text(desk.guideOnly ? "由你操作" : phaseName).foregroundStyle(tint).font(.system(size: 12))
                    Spacer()
                    stop
                    Button { desk.confirm(review:reviewID) } label: {
                        Label(desk.reviewLabel, systemImage: desk.needsRecheck ? "arrow.clockwise" : (desk.guideOnly ? "eye" : "checkmark"))
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 13).frame(height: 32)
                    }
                    .id(reviewID)
                    .buttonStyle(DeskButton(.primary))
                    .disabled(!desk.prompt.isEmpty)
                    .help(desk.guideOnly ? "只读取目标窗口，不代替你操作。" : "仅确认上方预览。修改指令后请按回车重新提交。")
                }
            }
        }
        .padding(.horizontal, 5)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !desk.message.isEmpty {
                Text(verbatim: desk.message)
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(desk.suggestions) { item in
                Button { desk.select(item.id) } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.symbol).frame(width: 18).foregroundStyle(Ink.mint)
                        Text(verbatim: item.title).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 5)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Ink.muted)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                }
                .buttonStyle(DeskButton(.chip))
                .disabled(working)
                .help(item.title)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var promptHint: String {
        if desk.phase == .question { return "补充信息，回车继续…" }
        if desk.computerMode && desk.recordingByHold { return "松开空格结束听写" }
        if desk.phase == .listening { return desk.recordingByHold ? "松开空格开始推理" : "点 ✓ 结束录音" }
        if working && desk.phase != .observing { return "输入新指令，回车替换当前任务…" }
        return desk.localChat || desk.context != nil ? "输入问题…" : "输入操作目标…"
    }

    private var composer: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                if let image = desk.context {
                    HStack(spacing: 2) {
                        Image(nsImage: image)
                            .resizable().scaledToFit().frame(width: 47, height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .accessibilityLabel("已附图片")
                        icon("xmark.circle.fill", "移除图片", action: desk.clearImage)
                            .disabled(working || desk.phase == .review)
                    }
                }
                if desk.phase == .listening {
                    Text(desk.prompt.isEmpty ? promptHint : desk.prompt).lineLimit(1)
                        .foregroundStyle(Ink.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("输入指令或提问", text: $desk.prompt,
                              prompt: Text(promptHint).foregroundColor(Ink.muted))
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .focused($editing)
                        .onSubmit { if desk.canSend { desk.send() } }
                }
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 25)
            HStack(spacing: 4) {
                Group {
                    if desk.computerMode {
                        if desk.dialogue == nil && !desk.guideOnly {
                            Button { desk.prepareDialogue()?.start() } label: {
                                Text("连续对话").fixedSize()
                                    .font(.system(size:12,weight:.medium)).foregroundStyle(Ink.mint)
                                    .padding(.horizontal,8).frame(height:28)
                            }
                            .buttonStyle(DeskButton(.chip))
                            .disabled(desk.phase == .question || !desk.prompt.isEmpty)
                            .help("开启本机麦克风和语音反馈。五分钟无指令自动结束。")
                            if desk.miniProfile == .v55 {
                                Button { desk.prepareNative()?.start() } label: { Text("原生双工").fixedSize().padding(.horizontal,7).frame(height:28) }
                                    .font(.system(size:12,weight:.medium))
                                    .foregroundStyle(Ink.aqua)
                                    .buttonStyle(DeskButton(.chip))
                                    .disabled(!desk.canBeginNative)
                                    .help("实验功能。模型就绪后开麦，5.5 直接听和说，不会执行操作。")
                            }
                        }
                        Toggle("只引导", isOn:$desk.guideOnly)
                            .fixedSize()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .disabled(desk.phase == .question || desk.dialogue != nil)
                            .help("只给出下一步提示。切换时清除已暂停的任务。")
                        Divider().frame(height:14).padding(.horizontal,4)
                    } else {
                        icon("viewfinder", "框选屏幕区域", action: desk.capture)
                        icon("photo", "添加本地图片", action: desk.attach)
                        icon("list.bullet.rectangle", desk.access ? "查看当前窗口控件" : "需要先授权辅助功能",
                             action: desk.inspect)
                            .disabled(!desk.access || desk.localChat)
                        Divider().frame(height: 14).padding(.horizontal, 4)
                    }
                    Button(action: desk.retarget) {
                        HStack(spacing: 5) {
                            if !desk.computerMode { Image(systemName:"macwindow") }
                            Text(verbatim: desk.target).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "arrow.clockwise").font(.system(size: 10))
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Ink.muted)
                        .padding(.horizontal, 6).frame(height: 28)
                    }
                    .buttonStyle(DeskButton(.subtle))
                    .help("当前目标为「\(desk.target)」。点按以更新为最近的前台应用")
                }
                .disabled(working || desk.phase == .review)
                Spacer(minLength: 3)
                if desk.dialogue == nil { microphone }
                Button(action: desk.send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 33, height: 33)
                }
                .buttonStyle(DeskButton(.primary))
                .disabled(!desk.canSend)
                .accessibilityLabel("发送")
                .help("发送（Return）")
            }
        }
        .padding(11)
        .background(.white.opacity(0.047), in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15)
                .strokeBorder(editing ? Ink.mint.opacity(0.60) : .white.opacity(0.14))
                .allowsHitTesting(false)
        }
    }

    private var microphone: some View {
        let recording = desk.phase == .listening
        let hint = recording ? "结束录音" : (desk.recordingDirectly ? "在本机用 MiniCPM-o 处理录音" : "开始本机听写")
        return Button(action: desk.microphone) {
            Image(systemName: recording ? "checkmark" : "mic.fill")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 33, height: 33)
        }
        .buttonStyle(DeskButton(recording || desk.recordingDirectly ? .primary : .chip))
        .disabled(desk.phase == .observing)
        .accessibilityLabel(hint)
        .help(hint)
    }

    private var stop: some View {
        let cancel = desk.phase == .review || desk.phase == .listening
        let pause = desk.computerMode && (desk.phase == .executing || desk.phase == .question)
        return Button(action: desk.stop) {
            HStack(spacing: 5) {
                Image(systemName: pause ? "pause.fill" : (cancel ? "xmark" : "stop.fill")).font(.system(size: 10, weight: .semibold))
                Text(pause ? "暂停" : (cancel ? "取消" : "停止"))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(cancel ? Ink.cream : Ink.coral)
            .padding(.horizontal, 10)
            .frame(height: 30)
        }
        .buttonStyle(DeskButton(.chip))
        .help(pause ? "暂停当前任务（Esc）" : (cancel ? "取消当前操作（Esc）" : "停止当前任务（Esc）"))
    }

    private func icon(_ symbol: String, _ hint: String, color: Color = Ink.muted,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 29, height: 29)
        }
        .buttonStyle(DeskButton(.subtle))
        .accessibilityLabel(hint)
        .help(hint)
    }
}

struct PanelDragArea: NSViewRepresentable {
    final class DragView: NSView {
        private var grabPoint = NSPoint.zero
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            grabPoint = event.locationInWindow
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window = window as? FloatingDesk else { return }
            let cursor = window.convertPoint(toScreen:event.locationInWindow)
            guard let screen = NSScreen.screens.first(where:{ $0.frame.contains(cursor) }) else { return }
            let origin = NSPoint(x:cursor.x - grabPoint.x, y:cursor.y - grabPoint.y)
            window.setFrameOrigin(window.boundedOrigin(origin,height:window.frame.height,on:screen))
        }
    }

    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

private enum Ink {
    static let graphite = Color(red: 0.086, green: 0.099, blue: 0.110)
    static let cream = Color(red: 0.975, green: 0.959, blue: 0.913)
    static let muted = Color(red: 0.704, green: 0.740, blue: 0.743)
    static let mint = Color(red: 0.46, green: 0.969, blue: 0.79)
    static let aqua = Color(red: 0.35, green: 0.84, blue: 0.97)
    static let gold = Color(red: 1, green: 0.803, blue: 0.51)
    static let coral = Color(red: 1, green: 0.60, blue: 0.54)
}

private struct DeskButton: ButtonStyle {
    enum Kind { case subtle, chip, primary }
    var kind: Kind
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    init(_ kind: Kind) { self.kind = kind }

    func makeBody(configuration: Configuration) -> some View {
        let fill = kind == .primary ? Ink.mint : Color.white.opacity(kind == .chip ? 0.072 : 0)
        let shape = RoundedRectangle(cornerRadius: kind == .primary ? 12 : 9, style: .continuous)
        configuration.label
            .foregroundStyle(kind == .primary ? Ink.graphite : Ink.cream)
            .contentShape(shape)
            .background(fill, in: shape)
            .background(.white.opacity(hovering && enabled ? 0.09 : 0), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(kind == .chip ? 0.07 : 0)) }
            .brightness(configuration.isPressed ? -0.13 : 0)
            .opacity(enabled ? 1 : 0.40)
            .onHover { hovering = $0 }
    }
}

private struct Mark: View {
    var body: some View {
        Canvas { context, _ in
            var arch = Path()
            arch.move(to: CGPoint(x: 4, y: 26))
            arch.addCurve(to: CGPoint(x: 21, y: 9),
                          control1: CGPoint(x: 11, y: 16), control2: CGPoint(x: 16, y: -1))
            arch.addLine(to: CGPoint(x: 30, y: 26))
            context.stroke(arch, with: .linearGradient(
                Gradient(colors: [Ink.mint, Ink.aqua]), startPoint: CGPoint(x: 4, y: 0),
                endPoint: CGPoint(x: 30, y: 24)), style: StrokeStyle(lineWidth: 4.3, lineCap: .round))
            var crossbar = Path()
            crossbar.move(to: CGPoint(x: 13, y: 24))
            crossbar.addQuadCurve(to: CGPoint(x: 29, y: 14), control: CGPoint(x: 23, y: 23))
            context.stroke(crossbar, with: .color(Ink.mint), style: StrokeStyle(lineWidth: 3.8, lineCap: .round))
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
    }
}

private struct VoiceRibbon: View {
    let phase: Phase
    let level: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animate = !reduceMotion && phase != .idle && phase != .review && phase != .failed
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !animate)) { tick in
            Canvas { context, size in
                let t = animate ? tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 120) : 0
                let gain = phase == .listening ? 0.16 + 0.84 * min(1, max(0, level)) : 0.84
                let colors = Gradient(colors: [Ink.aqua.opacity(0), Ink.aqua, Ink.mint, Ink.aqua.opacity(0)])
                let shade = GraphicsContext.Shading.linearGradient(colors, startPoint: .zero,
                                                                    endPoint: CGPoint(x: size.width, y: 0))
                for line in 0..<12 {
                    var path = Path()
                    let offset = Double(line) / 11
                    for step in 0...140 {
                        let x = Double(step) / 140
                        let envelope = pow(sin(x * .pi), 2)
                        let crest = sin(16 * x - 3.4 * t + 2.6 * offset)
                        let ripple = cos(28 * x + 2 * t - 3.3 * offset)
                        let signal = (0.65 * crest + 0.35 * ripple) * envelope
                        let point = CGPoint(x: size.width * x, y: size.height * (0.5 + 0.48 * gain * signal))
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    context.opacity = line == 0 || line == 11 ? 0.93 : 0.29
                    context.stroke(path, with: shade, lineWidth: line == 0 ? 1.65 : 0.85)
                }
            }
        }
    }
}

private struct PostPanel: View {
    @ObservedObject var post: PostConversation

    var status: String {
        switch post.phase {
        case .preparing: return "准备图文"
        case .paused: return "已暂停"
        case .review: return "等你核对"
        case .submitting: return "正在发布"
        case .ended: return "本次结果"
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:9) {
                HStack(spacing:9) {
                    Mark()
                    VStack(alignment:.leading,spacing:3) {
                        Text(post.rehearsal ? "小红书 · 语音演练" : "小红书 · 立即公开发布")
                            .font(.system(size:16,weight:.semibold))
                        Text(verbatim:post.archive?.lastPathComponent ?? "查找最新图文包")
                            .lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(Ink.muted)
                    }
                    Spacer(minLength:0)
                }.overlay { PanelDragArea() }
                if post.editable {
                    Button(action:post.toggleAudio) {
                        Label(post.listening ? "聆听中" : (post.spoken ? "关闭语音" : "开启语音"),
                              systemImage:post.listening ? "waveform" : "mic.slash")
                            .font(.system(size:12)).padding(.horizontal,9).frame(height:30)
                            .foregroundStyle(post.listening ? Ink.mint : Ink.muted)
                    }.buttonStyle(DeskButton(.chip))
                }
            }
            if let review = post.preview {
                let draft = review.preview.draft
                HStack(alignment:.top,spacing:12) {
                    if let cover = NSImage(contentsOfFile:draft.images[0]) {
                        Image(nsImage:cover).resizable().scaledToFit().frame(width:78,height:104)
                            .clipShape(RoundedRectangle(cornerRadius:6))
                    }
                    VStack(alignment:.leading,spacing:6) {
                        Text(verbatim:draft.title).font(.system(size:16,weight:.semibold)).textSelection(.enabled)
                        Text("\(draft.images.count) 张图   ·   \(draft.topics.count) 个话题   ·   \(review.infra ? Appointment.group : "不关联群聊")")
                            .font(.caption).foregroundStyle(Ink.mint)
                        ScrollView {
                            Text(verbatim:draft.body).font(.system(size:12)).foregroundStyle(Ink.muted)
                                .frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                        }.frame(height:60)
                    }
                }.padding(10).background(.white.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
            }
            HStack(spacing:9) {
                if post.phase == .preparing || post.phase == .submitting { ProgressView().controlSize(.small) }
                Text(status).fontWeight(.medium).foregroundStyle(Ink.mint)
                Text(verbatim:post.message).frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            }
            if post.editable {
                if !post.audioNotice.isEmpty { Text(verbatim:post.audioNotice).foregroundStyle(Ink.gold) }
                if !post.partial.isEmpty { Text(verbatim:"听到「\(post.partial)」").foregroundStyle(Ink.aqua).lineLimit(2) }
                HStack {
                    TextField("标题改成…   /   标题里加上 MiniCPM",text:$post.input)
                        .textFieldStyle(.plain).onSubmit(post.sendInput)
                    Button("应用",action:post.sendInput).disabled(post.input.isEmpty || !post.partial.isEmpty).buttonStyle(.plain).foregroundStyle(Ink.mint)
                }.padding(11).background(.white.opacity(0.075),in:RoundedRectangle(cornerRadius:10))
                if let code = post.readyCode, post.listening {
                    Text(verbatim:"播报结束后，说「确认发布 \(code.first!) \(code.last!)」或点下方按钮。")
                        .foregroundStyle(Ink.gold).font(.system(size:12))
                } else {
                    Text(post.rehearsal ? "仅在本机演练，不会发送。" : "确认后交给 Chrome 执行，届时无法撤回。")
                        .foregroundStyle(Ink.muted).font(.system(size:12))
                }
            }
            if post.phase != .submitting {
                HStack(spacing:9) {
                    Button(action:post.close) { Text(post.editable ? "取消" : "完成").padding(.horizontal,14).frame(height:34) }
                        .buttonStyle(DeskButton(.chip))
                    Spacer()
                    if post.editable {
                        Button { post.receive(post.phase == .paused ? "继续" : "暂停",final:true) } label: {
                            Text(post.phase == .paused ? "继续" : "暂停").padding(.horizontal,14).frame(height:34)
                        }.buttonStyle(DeskButton(.chip)).disabled(!post.partial.isEmpty)
                        if let code = post.readyCode {
                            Button { post.confirm(code) } label: {
                                Text(post.rehearsal ? "完成演练" : "立即公开发布").fontWeight(.semibold).padding(.horizontal,16).frame(height:34)
                            }.buttonStyle(DeskButton(.primary))
                        }
                    }
                }
            }
        }
        .padding(18)
        .onReceive(post.objectWillChange) { _ in (NSApp.delegate as? DeskApp)?.scheduleLayout() }
    }
}

@MainActor private struct DialogueStrip: View {
    @ObservedObject var desk: Desk
    @ObservedObject var session: ComputerDialogue

    var body: some View {
        HStack(spacing:10) {
            Image(systemName:"waveform.circle.fill")
                .font(.system(size:23))
                .foregroundStyle(Ink.mint)
            VStack(alignment:.leading,spacing:4) {
                Text(session.listening ? "本机聆听中 · 语音反馈已开启" : "正在开启麦克风…")
                    .font(.system(size:13,weight:.semibold))
                Text(session.partial.isEmpty
                        ? (desk.canConfirmByVoice ? "听完后说「确认执行」或「改成…」" : "说「停一下」暂停，或「结束对话」关麦")
                        : session.partial)
                    .lineLimit(1).truncationMode(.head)
                    .font(.system(size:12)).foregroundStyle(Ink.muted)
            }
            Spacer()
            Button { desk.endDialogue("已关闭麦克风，后续操作已暂停。") } label: {
                Label("结束",systemImage:"mic.slash.fill")
                    .padding(.horizontal,10).frame(height:28)
            }
            .buttonStyle(DeskButton(.chip))
            .accessibilityLabel("关闭连续对话并暂停任务")
        }
        .padding(11)
        .background(Ink.mint.opacity(0.08),in:RoundedRectangle(cornerRadius:13))
    }
}

private struct NativePanel: View {
    @ObservedObject var desk: Desk
    @ObservedObject var session: NativeDialogue

    private var status: String {
        switch session.phase {
        case .loading: return "正在加载本机模型，就绪后开启麦克风…"
        case .listening: return "正在听 · 可以说话"
        case .speaking: return "正在回答 · 仍在聆听"
        case .cutting: return "已停止播放，正在清除这次回复…"
        case .ended(let message): return message
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:8) {
                Image(systemName:"waveform.circle.fill").font(.system(size:22)).foregroundStyle(Ink.mint)
                Text("MiniCPM-o 5.5").fontWeight(.semibold)
                Text("原生双工 · 实验").foregroundStyle(Ink.muted)
                Spacer()
                Label(session.active ? "麦克风已开" : "麦克风已关",systemImage:session.active ? "mic.fill" : "mic.slash")
                    .font(.system(size:12)).foregroundStyle(session.active ? Ink.mint : Ink.muted)
            }
            HStack(spacing:10) {
                if session.phase == .loading || session.phase == .cutting { ProgressView().controlSize(.small) }
                Text(verbatim:status).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
                if session.active {
                    ProgressView(value:min(1,session.level*10)).progressViewStyle(.linear).tint(Ink.mint).frame(width:65)
                }
            }
            if !session.answer.isEmpty {
                Text(verbatim:session.answer).font(.system(size:15)).lineLimit(5).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(12)
                    .background(.white.opacity(0.06),in:RoundedRectangle(cornerRadius:10))
            }
            if session.active {
                HStack {
                    Text(session.latency.map { String(format:"上一秒录音用时 %.1f 秒",Double($0)/1000) } ?? "等待首次模型返回")
                    Spacer()
                    Text("待处理 \(session.buffered) 秒")
                }.font(.system(size:12).monospacedDigit()).foregroundStyle(Ink.aqua)
            }
            Text("本机听说，最长 5 分钟。小内存 Mac 可能明显延迟。回答不会操作电脑。")
                .font(.system(size:12)).foregroundStyle(Ink.muted).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:8) {
                Button(action:session.interrupt) { Text("打断").padding(.horizontal,12).frame(height:32) }
                    .disabled(session.phase != .speaking)
                    .buttonStyle(DeskButton(.chip))
                Button(action:desk.draftNativeAnswer) { Text("转为电脑任务草稿").padding(.horizontal,12).frame(height:32) }
                    .disabled(session.draft == nil).buttonStyle(DeskButton(.chip))
                Spacer()
                Button(action:desk.stop) { Text("结束").padding(.horizontal,16).frame(height:32) }.buttonStyle(DeskButton(.primary))
            }
        }
        .padding(18)
        .onReceive(session.objectWillChange) { _ in (NSApp.delegate as? DeskApp)?.scheduleLayout() }
    }
}
