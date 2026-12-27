import AppKit
import ApplicationServices

private let infraGroup = Appointment.group
private let groupLabels = ["关联群聊", "群聊"]
private let groupPrompts = ["选择群聊", "请选择群聊", "添加群聊", "选择关联群聊", "请选择关联群聊"]

private extension Field {
    var option: String { name.trimmingCharacters(in:.whitespacesAndNewlines) }
    var groupInput: Bool {
        groupLabels.contains(label) || groupPrompts.contains(label) || groupPrompts.contains(placeholder)
    }
    var isGroupPrompt: Bool {
        (value.isEmpty || groupPrompts.contains(value)) &&
            (groupPrompts.contains(option) || groupPrompts.contains(placeholder))
    }
    var isGroupName: Bool {
        option == infraGroup || (value == infraGroup && groupInput) ||
            (option.hasPrefix(infraGroup) && option.dropFirst(infraGroup.count)
                .wholeMatch(of:#/\s*[(（][0-9]+\s*人[）)]/#) != nil)
    }
}

private extension CreatorPage {
    var settings: ArraySlice<Field> {
        guard let editor else { return [] }
        return items.drop(while:{ !CFEqual($0.el,editor.el) }).dropFirst().prefix { $0.name != "笔记预览" }
    }

    var scheduleSwitch: Field? {
        let panel = settings
        let labels = panel.indices.filter { panel[$0].role == "AXStaticText" && panel[$0].option == "定时发布" }
        guard labels.count == 1, let i = labels.first else { return nil }
        let toggles = panel[(i+1)...].prefix(3).filter { $0.role == "AXCheckBox" }
        return toggles.count == 1 ? toggles.first : nil
    }

    var dateInput: Field? {
        guard let toggle = scheduleSwitch, toggle.value == "1" else { return nil }
        let row = settings.drop(while:{ !CFEqual($0.el,toggle.el) }).dropFirst().prefix { $0.role != "AXCheckBox" }
        let fields = row.filter {
            $0.role == "AXTextField" && ($0.value.wholeMatch(of:#/[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}/#) != nil ||
                $0.placeholder.contains("日期") || $0.placeholder.contains("时间"))
        }
        return fields.count == 1 ? fields.first : nil
    }

    var groupLinked: Bool {
        let panel = settings.filter { !$0.option.isEmpty || $0.isGroupPrompt }
        let targets = panel.indices.filter { panel[$0].isGroupName }
        guard targets.count == 1, let i = targets.first, !panel.contains(where:\.isGroupPrompt) else { return false }
        let item = panel[i]
        if item.groupInput && item.value == infraGroup { return true }
        guard ["AXButton", "AXStaticText", "AXGroup", "AXPopUpButton"].contains(item.role) else { return false }
        if i > 0 && groupLabels.contains(panel[i-1].option) { return true }
        return panel[..<i].contains { $0.option == "添加组件" } &&
            panel[(i+1)...].contains { $0.option == "更多设置" }
    }

    func logOptions(_ stage: String) {
        let known = groupLabels + groupPrompts + ["添加组件","更多设置","定时发布","公开可见","确定","确认"]
        let fields = items.compactMap { field -> String? in
            if known.contains(field.option) { return "\(field.role)/\(field.option)" }
            if field.isGroupName { return "\(field.role)/target" }
            if field.isGroupPrompt { return "\(field.role)/prompt" }
            if field.placeholder.contains("群聊") { return "\(field.role)/group-placeholder" }
            if field.label.contains("群聊") { return "\(field.role)/group-label" }
            if field.value.contains("群聊") { return "\(field.role)/group-value" }
            if field.caption.contains(infraGroup) { return "\(field.role)/target-substring" }
            if field.role == "AXTextField" { return "input/\(field.value.utf16.count)" }
            if field.role == "AXCheckBox" { return field.value == "1" ? "on" : "off" }
            return nil
        }
        let groupCount = items.filter { $0.caption.contains("群聊") }.count
        logStep("OPTIONS \(stage) groups=\(groupCount) " + fields.prefix(28).joined(separator:" "))
    }
}

extension CreatorPage {
    func verifyOptions(_ plan: Appointment) throws {
        switch plan.time {
        case .scheduled(let slot):
            guard dateInput?.value == slot else { throw DeskError("定时开关或发布时间回读不一致。") }
        case .immediate:
            guard scheduleSwitch?.value == "0" else { throw DeskError("未确认关闭定时发布，已停止。") }
        }
        if plan.infra {
            guard groupLinked else { throw DeskError("未能核实已关联 Agent4Infra 群聊。") }
        } else {
            let panel = settings
            let hasGroupField = panel.contains { groupLabels.contains($0.option) || $0.groupInput }
            guard !panel.contains(where:\.isGroupName), !hasGroupField || panel.contains(where:\.isGroupPrompt) else {
                throw DeskError("非 AI Infra 笔记的群聊设置未确认为空。")
            }
        }
    }
}

extension CreatorChrome {
    func configure(_ job: PublishJob, plan: Appointment) throws {
        func form() throws -> CreatorPage {
            guard let p = try page([CreatorPage.composer]), p.signedIn(job.account),
                  p.heading?.value == job.draft.title, let body = p.editor?.value,
                  Draft.normalized(body) == Draft.normalized(job.draft.body)
            else { throw DeskError("调整发布设置时账号或文案发生变化。") }
            return p
        }
        func blur() throws {
            guard let title = try form().heading else { throw DeskError("标题栏消失。") }
            try guardFocus()
            try title.el.put("AXFocused",kCFBooleanTrue)
            pause(0.35)
            guard let f = focused, CFEqual(f,title.el) else { throw DeskError("设置面板未关闭。") }
        }

        var current = try form()
        func configureTime() throws {
            guard let toggle = current.scheduleSwitch, toggle.enabled, ["0","1"].contains(toggle.value) else {
                throw DeskError("未找到唯一的定时开关。")
            }
            guard case .scheduled(let slot) = plan.time else {
                guard toggle.value == "0" else { throw DeskError("定时发布已开启，无法立即发布。") }
                return
            }
            if toggle.value == "0" { try click(toggle.el) }
            let field = try waitUntil(5,"未找到定时日期输入框。") {
                current = try form()
                return current.dateInput
            }
            if field.value != slot {
                try guardFocus()
                try field.el.put("AXFocused",kCFBooleanTrue)
                pause(0.2)
                guard let focus = focused, CFEqual(focus,field.el) else { throw DeskError("日期框未获得焦点。") }
                try key(0,.maskCommand)
                guard let live = try form().dateInput, CFEqual(field.el,live.el),
                      let f = focused, CFEqual(f,live.el) else { throw DeskError("日期输入框已变更。") }
                try paste(slot)
                try blur()
            }
            current = try form()
            guard current.dateInput?.value == slot else { throw DeskError("网页未保留目标发布时间。") }
        }
        do {
            try configureTime()
            logStep("OPTIONS time verified")
            if plan.infra && !current.groupLinked {
                func picker(_ p: CreatorPage) throws -> Field? {
                    let prompts = p.settings.filter(\.isGroupPrompt)
                    let matches = prompts.isEmpty ? p.settings.filter { groupLabels.contains($0.option) } : prompts
                    guard matches.count <= 1 else { throw DeskError("群聊入口不唯一。") }
                    return matches.first
                }
                if try picker(current) == nil {
                    for name in ["更多设置","添加组件"] {
                        let buttons = current.settings.filter { $0.option == name && $0.enabled }
                        guard buttons.count == 1, let show = buttons.first else { continue }
                        try click(show.el)
                        current = try form()
                        if try picker(current) != nil { break }
                    }
                }
                guard let open = try picker(current), open.enabled else { throw DeskError("未找到选择群聊入口。") }
                guard !current.settings.contains(where:\.isGroupName) else { throw DeskError("选择群聊前已有同名项，停止。") }
                let before = current
                try clickVerifiedControl(open)
                var searched = false
                let choice: Field = try waitUntil(8,"未找到完整匹配的 Agent4Infra 群聊。") {
                    current = try form()
                    let matches = current.items.filter { item in
                        item.isGroupName && item.role != "AXTextField" &&
                            !before.items.contains { CFEqual($0.el,item.el) }
                    }
                    guard matches.count <= 1 else { throw DeskError("存在同名群聊，停止。") }
                    if matches.isEmpty, !searched, let focus = focused,
                       let search = current.items.first(where:{ CFEqual($0.el,focus) && $0.role == "AXTextField" }),
                       search.value.isEmpty, search.enabled,
                       search.caption.contains("群聊") || (!before.items.contains { CFEqual($0.el,focus) } && search.caption.contains("搜索")) {
                        guard let f = focused, CFEqual(f,search.el) else { throw DeskError("群聊搜索焦点已变化。") }
                        searched = true
                        try paste(infraGroup)
                        logStep("OPTIONS group search")
                    }
                    return matches.first
                }
                guard choice.enabled else { throw DeskError("群聊不可选。") }
                logStep("OPTIONS group candidate matched")
                let confirm = current.items.filter { item in
                    item.role == "AXButton" && ["确认","确定"].contains(item.option) &&
                        !before.items.contains { CFEqual($0.el,item.el) }
                }
                guard confirm.count <= 1 else { throw DeskError("群聊确认入口不唯一。") }
                try clickVerifiedControl(choice)
                current = try form()
                if let button = confirm.first,
                   let live = current.items.first(where:{ CFEqual($0.el,button.el) && $0.option == button.option && $0.enabled }) {
                    try clickVerifiedControl(live)
                }
                try blur()
                current = try form()
                guard !current.items.contains(where:{ CFEqual($0.el,choice.el) }) else {
                    throw DeskError("群聊候选列表仍展开。")
                }
                try current.verifyOptions(plan)
            }
            pause(0.5)
            current = try form()
            try current.verifyOptions(plan)
            logStep("OPTIONS verified group=\(plan.infra ? infraGroup : "none")")
        } catch {
            current.logOptions("stopped")
            throw error
        }
    }
}
