import AppKit
import ApplicationServices

private extension CreatorPage {
    func checkEdit(_ job: PublishJob, change: TitleRevision, title: String) throws -> Field {
        guard signedIn(job.account), heading?.value == title, let body = editor?.value,
              Draft.normalized(body) == Draft.normalized(job.draft.body) else {
            throw DeskError("原题、账号或正文无法核对。")
        }
        let count = job.draft.images.count
        guard labels.contains("\(count)/18"),
              items.filter({ $0.role == "AXButton" && $0.name == "图片编辑器说明" }).count == count,
              labels.contains("公开可见") else { throw DeskError("图片数量或可见范围发生变化。") }
        try verifyOptions(Appointment(time:.scheduled(change.scheduledFor),infra:change.infra))
        let saveNames = ["保存修改","确认修改","提交修改","完成修改","保存","更新笔记","确认编辑","修改笔记","定时发布"]
        let actions = items.filter { $0.role == "AXButton" && saveNames.contains($0.name) && $0.enabled }
        guard actions.count == 1, let save = actions.first else {
            throw DeskError("没有唯一的编辑保存按钮。")
        }
        if save.name == "定时发布" {
            let query = URLComponents(url:location,resolvingAgainstBaseURL:false)?.queryItems ?? []
            guard location.path.contains("edit") || query.contains(where:{
                ["noteid","note_id","id","editid"].contains($0.name.lowercased()) && !($0.value ?? "").isEmpty
            }) else { throw DeskError("无法确认原笔记的编辑链接，禁止另发。") }
        }
        return save
    }
}

@MainActor struct TitleEditor {
    let job: PublishJob
    let chrome: CreatorChrome

    private func findEdit(in manager: CreatorPage, change: TitleRevision) throws -> Field {
        func refresh() throws -> CreatorPage {
            guard let page = try chrome.page([CreatorPage.manager]), page.signedIn(job.account),
                  page.managerTitleCount(change.oldTitle) == 1, page.managerTitleCount(change.newTitle) == 0
            else { throw DeskError("悬停后笔记管理页、账号或标题发生变化。") }
            return page
        }
        let anchor: Field
        switch try manager.titleEditControl(title:change.oldTitle) {
        case .found(let edit): return edit
        case .unrevealed(let title,_): anchor = title
        }
        try chrome.hoverVerifiedControl(anchor)
        pause(0.4)
        let live = try refresh()
        switch try live.titleEditControl(title:change.oldTitle) {
        case .found(let edit): return edit
        case .unrevealed(let title,let row):
            return try chrome.editIcon(in:row, title:title, original:change.oldTitle, page:live, refresh:refresh)
        }
    }

    func run(_ revision: TitleRevision) throws {
        var change = revision
        try chrome.route(CreatorPage.manager)
        let manager = try chrome.read(CreatorPage.manager,account:job.account) {
            $0.contains(change.oldTitle) || $0.contains(change.newTitle) ||
            $0.managerTitleCount(change.oldTitle) > 0 || $0.managerTitleCount(change.newTitle) > 0
        }
        if change.stage != .proposed {
            try confirm(manager,change:&change)
            return
        }
        guard manager.managerTitleCount(change.newTitle) == 0 else { throw DeskError("管理页已有同名新标题。") }
        let edit = try findEdit(in:manager,change:change)
        logStep("EDIT matched unique original role=\(edit.role)")
        try chrome.clickVerifiedControl(edit)
        var pending = ""
        let original = try waitUntil(22,"无法核实原笔记的编辑页面。") { () throws -> CreatorPage? in
            guard let page = try chrome.creatorPage(allowing: { _ in true }) else { return nil }
            do {
                _ = try page.checkEdit(job,change:change,title:change.oldTitle)
                return page
            } catch {
                if pending != error.localizedDescription {
                    pending = error.localizedDescription
                    let buttons = page.items.filter { $0.role == "AXButton" && $0.name.wholeMatch(of:#/[\p{Han}]{2,6}/#) != nil &&
                        $0.name.contains(#/编辑|修改|发布|保存|完成|确认|提交|更新/#) }.map(\.name)
                    logStep("EDIT pending \(pending) heading=\(page.heading?.value == change.oldTitle) bodyLength=\(page.editor?.value.count ?? -1) buttons=\(buttons.prefix(6))")
                }
                return nil
            }
        }
        let action = try original.checkEdit(job,change:change,title:change.oldTitle)
        guard let heading = original.heading, heading.enabled else { throw DeskError("原题不可编辑。") }
        logStep("EDIT verified body, images, group and time=\(change.scheduledFor) save=\(action.name)")
        try chrome.guardFocus()
        try heading.el.put("AXValue",change.newTitle as CFString)
        pause(0.5)
        let live = try waitUntil(8,"标题未回显。") { () throws -> CreatorPage? in
            guard let page = try chrome.creatorPage(allowing: { $0 == original.location }),
                  let title = page.heading, CFEqual(heading.el,title.el), title.value == change.newTitle,
                  page.editor?.value == original.editor?.value else { return nil }
            return page
        }
        let save = try live.checkEdit(job,change:change,title:change.newTitle)
        guard action.name == save.name else { throw DeskError("保存动作已变化。") }
        try chrome.guardFocus()
        try change.advance(to:.saving,for:job)
        try chrome.click(save.el)
        _ = try waitUntil(25,"未核实改题结果，禁止重复保存。") { () throws -> Bool? in
            guard let page = try chrome.creatorPage(allowing: { _ in true }) else { return nil }
            if page.location.path == CreatorPage.manager { return true }
            if page.location.path == CreatorPage.success || page.contains("修改成功") ||
                page.contains("保存成功") || page.contains("编辑成功") {
                try chrome.route(CreatorPage.manager)
                return true
            }
            return nil
        }
        let result = try chrome.read(CreatorPage.manager,account:job.account) {
            $0.managerTitleCount(change.newTitle) == 1 && $0.managerTitleCount(change.oldTitle) == 0
        }
        try confirm(result,change:&change)
    }

    private func confirm(_ page:CreatorPage, change:inout TitleRevision) throws {
        guard page.managerTitleCount(change.newTitle) == 1, page.managerTitleCount(change.oldTitle) == 0 else {
            throw DeskError("尚未确认原笔记改题成功，不再点击。")
        }
        if change.stage == .saving { try change.advance(to:.listed,for:job) }
        logStep("TITLE verified new=1 old=0")
    }
}
