import SwiftUI
import UniformTypeIdentifiers
import WebKit
import Combine

enum Modal: String, Identifiable {
    case search, commands, preferences, rename, newFolder, history, link, table, shortcuts, statistics, conflict, image
    var id: String { rawValue }
}

struct Feedback: Identifiable {
    let id = UUID()
    var text: String
    var error = false
    var actionLabel: String?
    var action: (() -> Void)?
}

@MainActor final class Manuscript: ObservableObject, Identifiable {
    let id = UUID()
    @Published var url: URL
    @Published var text: String
    @Published var mode: DisplayMode
    @Published var index: DocumentIndex
    @Published var dirty = false
    @Published var draftSaved = false
    @Published var conflict = false
    @Published var writeIssue:String?
    @Published var draftIssue:String?
    var problem:String? {draftIssue ?? writeIssue}
    @Published var visibleLine: Int = 0
    @Published var progress: Double = 0
    @Published var foldedHeadings = Set<String>()
    @Published var readingAnchor: CGRect?
    // The gap after the last block exists visually until the first edit.
    var readingGap = ""
    @Published var readingStyles: Set<String>? {
        didSet { if readingStyles == nil && readingAnchor != nil { readingAnchor = nil } }
    }
    @Published var selectionCount = 0
    @Published var cursorLocation = "1:1"
    @Published var findShown = false
    @Published var replaceShown = false
    @Published var query = ""
    @Published var replacement = ""
    @Published var matchCase = false
    @Published var resultText = ""
    @Published var feishuURL: URL?
    @Published var renderFailed = false
    @Published var loading = false
    var baseline: Data
    var format: TextSource.Format
    var position: ReadingPosition
    var selection: NSRange
    var editTime = Date.distantPast
    var saveWork: DispatchWorkItem?
    var indexWork: DispatchWorkItem?
    var revision = 0
    var lastScroll: (side: DisplayMode, date: Date)?
    var bookmark: String?
    weak var editor: EditorBridge?
    weak var reader: ReaderBridge?
    let undo: UndoManager = UndoManager()
    weak var lastStep:TextUndoStep?
    var displayName: String { url.stem }
    var needsAttention:Bool { conflict || problem != nil }
    var hasEdits: Bool { dirty || needsAttention }
    var saveStatus:String {
        if conflict { return "版本冲突" }
        if problem != nil { return "未保存" }
        if dirty { return draftSaved ? "草稿已保存" : "有未保存更改" }
        return "已保存"
    }
    init(url: URL, source: TextSource, data: Data, mode: DisplayMode, position: ReadingPosition) {
        self.url = url
        self.text = source.text
        self.format = source.format
        self.baseline = data
        self.mode = mode
        self.index = .make(source.text)
        self.position = position
        self.visibleLine = position.line
        self.progress = position.progress
        self.selection = NSRange(location: min(source.text.utf16.count, max(0, position.caret)), length: 0)
        undo.groupsByEvent = false
        undo.levelsOfUndo = 180
    }
    func updateIndex() {
        indexWork?.cancel()
        let value = text, stamp = revision
        let work = DispatchWorkItem { [weak self] in
            let value = DocumentIndex.make(value)
            DispatchQueue.main.async {
                if self?.revision == stamp { self?.index = value }
            }
        }
        indexWork = work
        DispatchQueue.global(qos:.userInitiated).asyncAfter(deadline:.now()+0.1,execute:work)
    }

    var recovery: Recovery { .init(path:url.path, text:text, date:Date(), baseline:baseline, format:format) }

    func changed(_ value: String) {
        guard !value.utf16.elementsEqual(text.utf16) else { return }
        text = value
        revision += 1
        editTime = Date()
        dirty = true
        draftSaved = false
        updateIndex()
    }

    func track(side: DisplayMode, line: Int, fraction: Double, progress: Double, sync: Bool) {
        let now = Date()
        if let previous = lastScroll, previous.side != side && now.timeIntervalSince(previous.date) < 0.12 { return }
        lastScroll = (side,now)
        let val = min(1,max(0,progress))
        position = ReadingPosition(line:max(0,line), fraction:min(max(fraction,0),1),progress:val,caret:selection.location)
        if visibleLine != line { visibleLine = line }
        if abs(self.progress-val) > 0.002 || val == 1 || val == 0 { self.progress = val }
        guard mode == .split && sync else { return }
        if side == .edit { reader?.scroll(to:position) } else { editor?.scroll(to:position) }
    }

    func jump(line: Int, select: Bool = false) {
        let row = max(0,min(index.lineStarts.count-1,line))
        position.line = row
        position.fraction = 0
        position.progress = 0
        visibleLine = row
        lastScroll = nil
        if select {
            selection = NSRange(location:index.offset(at:row),length:0)
            position.caret = selection.location
            editor?.select(selection)
        }
        reader?.scroll(to:position)
        editor?.scroll(to:position)
    }
}

@MainActor final class Workspace: ObservableObject {
    static let shared = Workspace()
    let library: Library
    let fm = FileManager.default
    var shelf: Shelf
    @Published var prefs: Preferences { didSet { scheduleState() } }
    @Published var docs: [Manuscript] = []
    @Published var tabGroups:[TabGroup<UUID>] = []
    var showsTabs:Bool { !focus && (docs.count > 1 || !tabGroups.isEmpty) }
    @Published var active: Manuscript?
    @Published var roots: [FileNode] = []
    @Published var favorites: [String] = [] { didSet { scheduleState() } }
    @Published var recent: [String] = []
    @Published var collapsed: Set<String> = [] { didSet { scheduleState() } }
    @Published var sidebar = true
    @Published var outline = true
    @Published var compactOutline = false
    @Published var floatingOutline = false
    var showsOutline:Bool {
        get { compactOutline ? floatingOutline : outline }
        set { if compactOutline { floatingOutline = newValue } else { outline = newValue } }
    }
    @Published var focus = false { didSet { if focus {floatingOutline = false} } }
    @Published var busy = false
    @Published var exporting = false
    @Published var convertingToFeishu = false
    private(set) var conflictTarget:Manuscript?
    private var pendingOpen:[URL] = []
    @Published var modal: Modal? {
        didSet {
            if modal != .conflict {conflictTarget = nil}
            if modal == nil && !pendingOpen.isEmpty {
                let urls = pendingOpen
                pendingOpen.removeAll()
                DispatchQueue.main.asyncAfter(deadline:.now()+0.3){[weak self] in self?.openFromSystem(urls)}
            }
        }
    }
    func showConflict(_ doc:Manuscript) {
        conflictTarget = doc
        modal = .conflict
    }
    func openFromSystem(_ urls:[URL]) {
        launch()
        if modal != nil { pendingOpen.append(contentsOf:urls) }
        else {start(urls)}
    }
    @Published var toast: Feedback?
    @Published var goBack: [URL] = []
    @Published var goForward: [URL] = []
    @Published var showRecent = false
    @Published var showStars = false
    @Published var dragging = false
    @Published var showFormatting = true
    var splitFraction:CGFloat = 0.5
    @Published var isBooted = false
    @Published var directoryProblems: [String] = []
    var previewImage: NSImage?
    var renameTarget: URL?
    var targetFolder: URL?
    var newLinkText = ""
    var stateWork: DispatchWorkItem?
    var scanID = UUID()
    @Published var closedTabs:[URL] = []
    #if OCTOMARK_QA
    let pasteboard = NSPasteboard.withUniqueName()
    #else
    var pasteboard:NSPasteboard { .general }
    #endif
    private var bootError: String?

    init(library: Library = .main, samples: URL? = Bundle.main.resourceURL?.appendingPathComponent("Examples")) {
        self.library = library
        var info = Shelf()
        do {
            try library.prepare(samples:samples)
            info = try library.readShelf()
        } catch { bootError = error.localizedDescription }
        shelf = info
        prefs = info.preferences
        favorites = info.stars
        recent = info.recent
        collapsed = info.collapsed
        outline = info.outline
        sidebar = info.sidebar
    }

    func launch() {
        guard !isBooted else { return }
        let list = (prefs.restore ? shelf.tabs : []) + library.draftPaths()
        let previous = shelf.active
        for path in list {
            let u = URL(fileURLWithPath:path)
            if fm.fileExists(atPath:path) || library.readDraft(u) != nil {
                open(u,history:false,remember:false)
            }
        }
        if let previous, let preferred = docs.first(where:{$0.url.path == previous}) { active = preferred }
        if docs.isEmpty && fm.fileExists(atPath:library.welcome.path) {
            open(library.welcome,mode:.read,history:false)
        }
        if prefs.restore, let saved=shelf.tabGroups, !saved.isEmpty {restoreGroups(saved)}
        isBooted = true
        rescan()
        if let error = bootError { fail(error) }
        if docs.contains(where:\.dirty) { notify("已恢复上次未写回的草稿") }
    }

    func rescan() {
        let paths = [library.files] + shelf.folders.map { URL(fileURLWithPath:$0) }
        busy = true
        let token = UUID()
        scanID = token
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            var errors:[String] = []
            let trees = paths.map { FileNode.catalog($0,errors:&errors) }
            let failed = errors
            DispatchQueue.main.async {
                guard let self, self.scanID == token else { return }
                self.roots = trees
                self.directoryProblems = failed
                self.busy = false
            }
        }
    }

    var allURLs: [URL] {
        var seen: Set<String> = []
        return (docs.map(\.url) + roots.flatMap(\.files) + recent.map { URL(fileURLWithPath:$0) }).filter { seen.insert($0.path).inserted }
    }

    func persist() {
        stateWork?.cancel()
        shelf.tabs = docs.map { $0.url.path }
        let paths = Dictionary(uniqueKeysWithValues:docs.map{($0.id,$0.url.path)})
        shelf.tabGroups = tabGroups.map { $0.mapped { paths[$0] } }
        shelf.active = active?.url.path
        shelf.preferences = prefs
        shelf.stars = favorites
        shelf.recent = recent
        shelf.collapsed = collapsed
        shelf.outline = outline
        shelf.sidebar = sidebar
        for doc in docs { capture(doc) }
        do { try library.writeShelf(shelf) }
        catch { fail("无法保存工作区设置。\(error.localizedDescription)") }
    }

    func capture(_ doc: Manuscript) {
        var p = doc.position
        p.caret = doc.selection.location
        shelf.positions[doc.url.path] = p
        shelf.modes[doc.url.path] = doc.mode
    }
    func scheduleState() {
        guard isBooted else { return }
        stateWork?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.persist() }
        stateWork = task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45,execute:task)
    }
    func notify(_ text: String, error: Bool = false, actionLabel: String? = nil, action: (() -> Void)? = nil) {
        let notice = Feedback(text:text,error:error,actionLabel:actionLabel,action:action)
        toast = notice
        DispatchQueue.main.asyncAfter(deadline:.now()+(error ? 9 : action != nil ? 7 : 2.2)) { [weak self] in
            if self?.toast?.id == notice.id { self?.toast = nil }
        }
    }
    func fail(_ message: String) { notify(message,error:true) }
    func toggleStar(_ url: URL) {
        if favorites.contains(url.path) { favorites.removeAll { $0 == url.path } }
        else { favorites.insert(url.path,at:0); showStars = true }
    }
    func toggleCollapsed(_ id: String) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
    }

    func addFolder(_ url: URL) {
        let path = url.normalized.path
        if library.files.path != path && !shelf.folders.contains(path) { shelf.folders.append(path) }
        collapsed.remove(path)
        sidebar = true
        focus = false
        rescan()
        scheduleState()
    }
    func detach(_ url: URL) {
        shelf.folders.removeAll { $0 == url.path }
        rescan()
        scheduleState()
    }
}
