import AppKit
import ApplicationServices

private enum BodyCounter: String {
    case missing, zero, occupied

    init(_ labels: [String]) {
        self = .missing
        // Chrome may expose the numerator, slash and limit as separate static labels.
        let text = labels.map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.joined(separator:"\n")
        for match in text.matches(of: #/(?m)^([0-9]+)\s*/\s*1000$/#) {
            guard match.1 == "0" else { self = .occupied; return }
            self = .zero
        }
    }
}

private enum ComposerValue: String {
    case empty, padding, placeholder, occupied, unreadable

    static let bodyHint = "输入正文描述，真诚有价值的分享予人温暖"
    static func isBodyHint(_ value: String) -> Bool {
        value == bodyHint || value == bodyHint + "\n" || value == bodyHint + "\r\n"
    }

    init(_ value: String?, length: Int?, placeholder: String?, bodyCounter: BodyCounter?) {
        guard let value else { self = .unreadable; return }
        if let length, length < 0 || length > value.utf16.count { self = .unreadable; return }
        if bodyCounter == .occupied { self = .occupied; return }
        if value.isEmpty { self = .empty }
        else if value.unicodeScalars.allSatisfy({
            $0.properties.isWhitespace || $0 == "\u{200b}" || $0 == "\u{feff}" || $0 == "\u{2060}"
        }) { self = .padding }
        else if bodyCounter == nil, length == 0, placeholder == "填写标题会有更多赞哦",
                value == placeholder { self = .placeholder }
        else if let bodyCounter, Self.isBodyHint(value),
                placeholder == "" || placeholder == Self.bodyHint {
            self = bodyCounter == .zero ? .placeholder : .unreadable
        }
        else { self = .occupied }
    }
}

private extension Field {
    func requireBlank(bodyCounter: BodyCounter = .missing) throws {
        let title = role == "AXTextField"
        let length = (el.attr("AXNumberOfCharacters") as? NSNumber)?.intValue
        let live = el.attr("AXValue") as? String
        let state = ComposerValue(live, length:length, placeholder:placeholder, bodyCounter:title ? nil : bodyCounter)
        logStep("FORM \(title ? "title" : "body") state=\(state.rawValue) utf16=\(live?.utf16.count ?? -1) chars=\(length ?? -1) counter=\(title ? "-" : bodyCounter.rawValue)")
        switch state {
        case .empty, .padding, .placeholder: return
        case .occupied: throw DeskError(title ? "草稿已有标题，停止。" : "草稿已有正文，停止。")
        case .unreadable: throw DeskError("无法核实草稿是否为空，停止。")
        }
    }
}

extension CreatorChrome {
    private func fileSheet() throws -> AXUIElement {
        try guardFocus(allowSheet:true)
        guard let sheet = panel, sheet.string("AXIdentifier") == "open-panel" || sheet.string("AXDescription") == "打开" else {
            throw DeskError("未能确认 Chrome 打开文件面板。")
        }
        return sheet
    }

    private func files(_ directory:URL) throws -> [(AXUIElement, String, Bool)] {
        let dialog = try fileSheet()
        guard let list = dialog.find({ $0.string("AXIdentifier") == "ListView" }) else { return [] }
        let rows = (list.attr("AXRows") as? [AXUIElement] ?? list.kids).filter{$0.role=="AXRow"}
        return rows.compactMap { row in
            guard let element = row.find({$0.role == "AXTextField" && $0.url?.isFileURL==true}), let file = element.url,
                  file.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path else { return nil }
            return (row,file.path,(row.attr("AXSelected") as? Bool) == true)
        }
    }
    func attach(_ draft:Draft) throws {
        _ = try waitUntil(8,"未打开文件选择器。") { self.panel }
        _ = try fileSheet()
        pause(0.6)
        try key(5,[.maskCommand,.maskShift],sheet:true)
        let location: AXUIElement = try waitUntil(6,"未找到前往文件夹。") {
            try self.guardFocus(allowSheet:true)
            let systemFocus = AXUIElementCreateSystemWide().element("AXFocusedUIElement")
            for case let e? in [self.focused, systemFocus] where e.string("AXIdentifier") == "PathTextField" {
                return e
            }
            return self.panel?.find { $0.string("AXIdentifier") == "PathTextField" }
        }
        logStep("FOLDER path field ready")
        let path = draft.dir.path + "/"
        try location.put("AXValue",path as CFString)
        pause(0.45)
        guard location.string("AXValue")==path else { throw DeskError("未能验证图片目录。") }
        try key(36,sheet:true)
        _ = try waitUntil(5,"前往文件夹仍在等待确认。") {
            location.string("AXIdentifier") != "PathTextField" || location.attr("AXFocused") as? Bool == false ? true : nil
        }
        pause(0.5)
        try key(19,.maskCommand,sheet:true)
        pause(0.6)
        let rows = try waitUntil(7,"无法验证待上传的卡片目录。") { () -> [(AXUIElement,String,Bool)]? in
            let list = try self.files(draft.dir)
            return list.count == draft.images.count ? list : nil
        }
        if rows.map({$0.1}) != draft.images {
            guard let nameHeader = try fileSheet().find({ $0.string("AXIdentifier")=="name" && $0.role=="AXButton" }) else {
                throw DeskError("未能找到按名称排列按钮。")
            }
            try nameHeader.press()
            pause(0.7)
        }
        let ordered = try files(draft.dir)
        guard ordered.map({$0.1}) == draft.images, let first = ordered.first else { throw DeskError("图片排序不符。") }
        let dialog = try fileSheet()
        guard let list = dialog.find({ $0.string("AXIdentifier")=="ListView" }) else { throw DeskError("文件列表消失。") }
        try? list.put("AXFocused",kCFBooleanTrue)
        try? list.put("AXSelectedRows",ordered.map{$0.0} as CFArray)
        pause(0.28)
        if try files(draft.dir).filter({$0.2}).map({$0.1}) != draft.images {
            try first.0.put("AXSelected",kCFBooleanTrue)
            try? list.put("AXSelectedRows",[first.0] as CFArray)
            for _ in ordered.dropFirst() { try key(125,.maskShift,sheet:true) }
        }
        let selected = try files(draft.dir)
        guard selected.map({$0.1}) == draft.images && selected.allSatisfy({$0.2}),
              let accept = try fileSheet().find({$0.string("AXIdentifier")=="OKButton" && $0.role=="AXButton"}),
              accept.attr("AXEnabled") as? Bool == true else { throw DeskError("未能核实所选文件和图片顺序。") }
        logStep("IMAGES verified=\(selected.count) order=ascending")
        try accept.press()
        _ = try waitUntil(14,"Chrome 未关闭文件面板。") { self.panel == nil ? true : nil }
    }

    func startImages(account:String, brain:PublisherBrain) throws {
        try route(CreatorPage.composer)
        let p = try read(CreatorPage.composer,account:account) { $0.contains("上传图文") && $0.heading == nil }
        var seen = Set<String>()
        let options = p.labels.filter{["上传图文","上传视频","写长文","发播客"].contains($0) && seen.insert($0).inserted}
        let mode = try brain.choose(goal:"用户要用解压的多张 PNG 或 JPG 卡片配正文发布小红书笔记。请选择保留原图的发布类型。",options:options)
        guard mode == "上传图文" else { throw DeskError("模型未选择图文模式。") }
        let live = try read(CreatorPage.composer,account:account) { $0.contains(mode) && $0.heading == nil }
        let tabs = live.items.filter { $0.name == mode && $0.role == "AXStaticText" }
        for t in tabs.reversed() {
            try? click(t.el)
            pause(0.45)
            if try page([CreatorPage.composer])?.button("上传图片") != nil { break }
        }
        let form = try read(CreatorPage.composer,account:account,timeout:6) { $0.button("上传图片") != nil && $0.heading == nil }
        guard let upload = form.button("上传图片") else { throw DeskError("找不到上传图片按钮。") }
        logStep("MODE verified")
        try click(upload.el)
    }

    func fill(_ job: PublishJob) throws {
        let d = job.draft
        func uploaded(_ page: CreatorPage) -> Bool {
            page.contains("\(d.images.count)/18") && page.heading != nil && page.editor != nil &&
            page.items.filter{$0.role == "AXButton" && $0.name == "图片编辑器说明"}.count == d.images.count &&
            !page.labels.contains(where: { $0.hasPrefix("上传中") || $0.hasPrefix("上传失败") })
        }
        let initial = try read(CreatorPage.composer,account:job.account,timeout:60,until:uploaded)
        logStep("UPLOAD count=\(d.images.count)")
        func counter(_ page: CreatorPage, _ editor: Field) -> BodyCounter {
            let nearby = page.items.drop(while:{ !CFEqual($0.el,editor.el) }).dropFirst().prefix {
                $0.role != "AXTextField" && $0.role != "AXTextArea" && $0.name != "笔记预览"
            }
            return BodyCounter(nearby.filter { $0.role == "AXStaticText" }.map(\.name))
        }
        func checkBody(_ form: CreatorPage, forPaste: Bool = false) throws -> Field {
            guard let editor = form.editor, let title = form.heading else { throw DeskError("编辑区消失。") }
            let count = counter(form,editor)
            if ComposerValue.isBodyHint(editor.value) {
                logStep("FORM body hint=matched counter=\(count.rawValue)")
            }
            // A visible hint can disappear on focus. An occupied counter always vetoes the probe.
            if !ComposerValue.isBodyHint(editor.value) || count == .occupied {
                try editor.requireBlank(bodyCounter:count)
                if !forPaste { return title }
            }
            try guardFocus()
            try editor.el.put("AXFocused",kCFBooleanTrue)
            pause(0.25)
            guard let live = try page([CreatorPage.composer]), live.signedIn(job.account), uploaded(live),
                  let heading = live.heading, heading.value == title.value, let body = live.editor, CFEqual(body.el,editor.el)
            else { throw DeskError("草稿或编辑区发生变化，停止。") }
            try body.requireBlank(bodyCounter:counter(live,body))
            guard let f = focused, CFEqual(f,editor.el) else { throw DeskError("正文区域未获得焦点。") }
            return heading
        }
        func requireEmptyForm(_ page: CreatorPage) throws -> Field {
            let title = try checkBody(page)
            try title.requireBlank()
            return title
        }
        _ = try requireEmptyForm(initial)
        pause(0.5)
        let settled = try read(CreatorPage.composer,account:job.account,timeout:5,until:uploaded)
        let title = try requireEmptyForm(settled)
        try guardFocus()
        try title.el.put("AXValue",d.title as CFString)
        let ready = try read(CreatorPage.composer,account:job.account,timeout:5) {
            uploaded($0) && $0.heading?.value == d.title
        }
        _ = try checkBody(ready,forPaste:true)
        try paste(d.body)
        _ = try read(CreatorPage.composer,account:job.account,timeout:6) { p in
            Draft.normalized(p.editor?.value ?? "") == Draft.normalized(d.body)
        }
        logStep("COPY verified")
        for tag in d.topics.reversed() {
            pause(0.55)
            guard let form = try self.page([CreatorPage.composer]), form.signedIn(job.account),
                  let body = form.editor, let focused = self.focused, CFEqual(body.el,focused),
                  Draft.normalized(body.value) == Draft.normalized(d.body) else { throw DeskError("话题处理时正文或焦点变化。") }
            let firstChoice = form.labels.first { $0.hasPrefix("#") && ($0 == tag || $0.hasPrefix(tag+" ")) && $0.count <= 400 }
            guard firstChoice != nil || form.items.contains(where:{$0.name.hasPrefix(tag+" ") && $0.name.contains("浏览")}) else { break }
            // Require the exact topic to be the first visible suggestion. Never substitute a related topic.
            let menu = form.items.drop(while:{$0.name != "笔记预览"}).first(where:{$0.name.hasPrefix("#") && ($0.role=="AXStaticText" || $0.role=="AXGroup")})
            guard let entry = menu, entry.name == tag || entry.name.hasPrefix(tag+" ") else { break }
            if entry.name == tag { try click(entry.el) }
            else { try key(36) }
            pause(0.25)
            guard let value = try self.page([CreatorPage.composer])?.editor?.value, value.contains(tag+"[话题]#") else { break }
            if tag != d.topics.first { for _ in 1...3 { try key(123) } }
        }
        let final = try read(CreatorPage.composer,account:job.account,timeout:4){$0.heading?.value == d.title}
        try final.heading?.el.put("AXFocused",kCFBooleanTrue)
        pause(0.5)
    }
}
