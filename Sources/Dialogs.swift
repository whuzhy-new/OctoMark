import SwiftUI

struct DialogRouter:View {
    @ObservedObject var app:Workspace
    let modal:Modal
    var body:some View {
        Group {
            switch modal {
            case .commands,.search: QuickOpen(app:app,commands:modal == .commands)
            case .preferences: SettingsPanel(app:app)
            case .rename,.newFolder: NameDialog(app:app,folder:modal == .newFolder)
            case .shortcuts: ShortcutGuide()
            case .image: ImagePreview(app:app)
            case .conflict:
                if let target = app.conflictTarget {ConflictPanel(app:app,doc:target)}
            default:
                if let doc = app.active {
                    switch modal {
                    case .link: LinkDialog(app:app)
                    case .history: HistoryPanel(app:app,doc:doc)
                    case .statistics: StatisticsPanel(doc:doc)
                    case .table: TableDialog(app:app)
                    default: EmptyView()
                    }
                }
            }
        }
    }
}

struct SheetTitle:View {
    let text:String
    @Environment(\.dismiss) var dismiss
    let escapeCloses:Bool
    init(_ text:String,escapeCloses:Bool = true) {
        self.text = text
        self.escapeCloses = escapeCloses
    }
    var body:some View {
        HStack {
            Text(text).font(.system(size:17,weight:.semibold))
            Spacer()
            ToolButton("xmark","关闭",size:26) { dismiss() }
                .keyboardShortcut(escapeCloses ? .cancelAction : nil)
        }
    }
}

struct CommitBar:View {
    let label:String
    var disabled = false
    var save:()->Void
    @Environment(\.dismiss) var dismiss
    var body:some View {
        HStack {
            Spacer()
            Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(label,action:save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(disabled)
        }.controlSize(.large)
    }
}

struct NameDialog:View {
    @ObservedObject var app:Workspace
    var folder:Bool
    @State private var value = ""
    @State private var error = ""
    @FocusState var focus:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:17) {
            Text(folder ? "新建文件夹" : "重命名文稿").font(.headline)
            TextField(folder ? "文件夹名称" : "文件名",text:$value)
                .paperField($focus).controlSize(.large).onSubmit(commit)
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout).transition(.opacity) }
            CommitBar(label:folder ? "新建" : "重命名",disabled:value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,save:commit)
        }.motion(Motion.appear,value:error.isEmpty).padding(Brand.sheetPadding).frame(width:398).onAppear {
            value = folder ? "" : (app.renameTarget?.stem ?? "")
            focus = true
        }
    }
    func commit() {
        do {
            if folder { try app.makeFolder(value) } else { try app.rename(value) }
            app.modal = nil
        } catch { self.error = error.localizedDescription }
    }
}
struct LinkDialog:View {
    @ObservedObject var app:Workspace
    @State var label = ""
    @State var url = ""
    @FocusState var focus:Bool
    @FocusState private var labelFocus:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text("插入链接").font(.headline)
            TextField("显示文字",text:$label).paperField($labelFocus)
            TextField("网址、相对路径或 #标题",text:$url).paperField($focus)
            CommitBar(label:"插入",disabled:url.trimmingCharacters(in:.whitespaces).isEmpty){
                let target = url.trimmingCharacters(in:.whitespacesAndNewlines)
                app.modal = nil
                app.format(.link(label.isEmpty ? target : label,target))
            }
        }.controlSize(.large).padding(Brand.sheetPadding).frame(width:432)
            .onAppear { label = app.newLinkText; focus = true }
    }
}

struct TableDialog:View {
    @ObservedObject var app:Workspace
    @State var rows = 3
    @State var cols = 3
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text("插入表格").font(.headline)
            Grid(horizontalSpacing:4,verticalSpacing:4) {
                ForEach(0..<6,id:\.self) { i in
                    GridRow {
                        ForEach(0..<8,id:\.self) { j in
                            let fill = i < rows && j < cols
                            Button { rows = i+1; cols = j+1 } label: {
                                RoundedRectangle(cornerRadius:3).fill(fill ? Brand.accent.opacity(0.22):Color.secondary.opacity(0.09))
                                    .overlay(RoundedRectangle(cornerRadius:3).stroke(fill ? Brand.accent.opacity(0.65) : Color.secondary.opacity(0.26)))
                                    .frame(width:34,height:20)
                                    .motion(Motion.hover,value:fill)
                            }.buttonStyle(.plain).accessibilityLabel("\(i+1) 行 \(j+1) 列")
                        }
                    }
                }
            }
            HStack {
                Stepper("数据行 \(rows)",value:$rows,in:1...50)
                Spacer()
                Stepper("列 \(cols)",value:$cols,in:1...12)
            }
            CommitBar(label:"插入") { app.modal = nil; app.format(.table(rows,cols)) }
        }.padding(Brand.sheetPadding)
    }
}

struct ImagePreview:View {
    @ObservedObject var app:Workspace
    @State private var zoom = 1.0
    var body:some View {
        VStack {
            HStack {
                ToolButton("minus.magnifyingglass","缩小"){zoom = max(1,zoom-0.5)}
                Button("\(Int(zoom*100))%") { zoom = 1 }.buttonStyle(.plain)
                ToolButton("plus.magnifyingglass","放大"){zoom = min(5,zoom+0.5)}
                Spacer()
                ToolButton("xmark","关闭"){app.modal = nil}.keyboardShortcut(.cancelAction)
            }
            if let image = app.previewImage {
                GeometryReader { geo in
                    ScrollView([.horizontal,.vertical]) {
                        Image(nsImage:image).resizable().scaledToFit()
                            .frame(width:geo.size.width*zoom,height:geo.size.height*zoom)
                            .motion(Motion.appear,value:zoom)
                    }
                }
            }
        }.padding(16).frame(width:760,height:506)
        .onDisappear { app.previewImage = nil }
    }
}

struct ConflictPanel:View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    @State var external:String?
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            SheetTitle("处理文件变更")
            Text("「\(doc.url.lastPathComponent)」在其他位置发生了变化。").font(.headline)
            HStack {
                version("当前草稿",doc.text)
                version("磁盘文件",external ?? "文件已移动、删除或暂时无法读取。")
            }
            Text("载入磁盘版时，OctoMark 会先把草稿放入版本历史。另存草稿会保留磁盘上的原文件。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("稍后处理"){app.modal = nil}
                Spacer()
                Button("载入磁盘版"){app.modal = nil;app.keepDisk(doc)}.disabled(external == nil)
                Button("草稿另存为…"){
                    app.modal = nil
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.22) { app.saveCopy(doc) }
                }.buttonStyle(.borderedProminent)
            }
        }.padding(Brand.sheetPadding).frame(width:630).onAppear {
            external = try? TextSource.load(TextSource.read(doc.url)).text
        }
    }
    func version(_ label:String,_ text:String) -> some View {
        VStack(alignment:.leading) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.topLeading)
                    .font(.system(size:12,design:.monospaced)).padding(10)
            }.frame(height:210).background(.quaternary,in:RoundedRectangle(cornerRadius:Brand.radius))
        }
    }
}

struct HistoryPanel:View {
    @ObservedObject var app:Workspace
    @ObservedObject var doc:Manuscript
    @State var items:[Version] = []
    @StateObject private var choice=ListChoice<String>(clearOnBlur:false)
    private var selected:Set<String> {
        choice.value.engaged ? choice.value.members : Set(items.prefix(1).map(\.id))
    }
    @State private var loaded:(id:String,text:String)?
    private var text:String? {
        guard selected.count==1,let loaded,selected.contains(loaded.id) else {return nil}
        return loaded.text
    }
    private var versions:some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing:2) {
                    ForEach(items) { item in
                        let picked=selected.contains(item.id)
                        Button {
                            choice.click(item.id,current:items.first?.id)
                        } label: {
                            HStack(spacing:4) {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(item.date.formatted(.dateTime.year().month().day())).fontWeight(.medium)
                                    Text(item.date.formatted(.dateTime.hour().minute().second())).font(.caption).monospacedDigit()
                                }
                                Spacer(minLength:0)
                                if picked && selected.count>1 {Image(systemName:"checkmark.circle.fill").font(.caption)}
                            }.padding(8).foregroundStyle(picked ? Brand.accent:Color.primary)
                                .background(picked ? Brand.accent.opacity(0.115):.clear,in:.rect(cornerRadius:Brand.radius))
                                .contentShape(Rectangle()).motion(Motion.tab,value:picked)
                        }.buttonStyle(.plain).id(item.id)
                            .listRowID("history."+item.url.lastPathComponent)
                            .accessibilityAddTraits(picked ? .isSelected:[])
                    }
                }.padding(6)
            }.listKeys(choice,order:items.map(\.id)) { action,_ in
                switch action {
                case .open,.space:
                    if let id=choice.target {choice.click(id,flags:[])}
                case .copy:
                    if let text {app.copy(text)}
                    else {return false}
                default: return false
                }
                return true
            }.onChange(of:choice.value.lead) { _,id in if let id {proxy.scrollTo(id)} }
        }.frame(minWidth:150,idealWidth:168,maxWidth:215)
    }
    var body:some View {
        VStack(spacing:15) {
            SheetTitle("版本历史")
            if items.isEmpty {
                ContentUnavailableView {
                    Label("还没有历史版本",systemImage:"clock.arrow.circlepath")
                } description:{Text("文件内容写回磁盘时，OctoMark 会保留修改前的版本。")}
            } else {
                HSplitView {
                    versions
                    PageSwap(key:selected) {
                        ScrollView {
                            if selected.count>1 {
                                LazyVStack(alignment:.leading,spacing:16) {
                                    ForEach(items.filter{selected.contains($0.id)}) { item in
                                        VersionExcerpt(item:item)
                                    }
                                }.padding(14)
                            } else if selected.count==1 {
                                Text(text ?? "无法读取所选版本。").textSelection(.enabled).lineSpacing(5).padding(14)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                            }
                        }
                    }.frame(minWidth:300).background(.background)
                }.clipShape(RoundedRectangle(cornerRadius:Brand.radius))
                HStack {
                    Text("最多保留 40 版，恢复前会保留当前内容。").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复此版本"){
                        if let text { app.modal = nil;app.restore(doc,text:text) }
                    }.buttonStyle(.borderedProminent).disabled(text == nil || text == doc.text)
                        .listRowID("history.restore")
                }
            }
        }.padding(Brand.sheetPadding).frame(width:660,height:430).onAppear {
            items = app.library.history(doc.url)
        }.onChange(of:selected,initial:true) {
            loaded=nil
            if selected.count==1,let id=selected.first,
               let value=try? TextSource.load(TextSource.read(URL(fileURLWithPath:id))).text {
                loaded=(id,value)
            }
        }
    }
}

private struct VersionExcerpt:View {
    let item:Version
    @State private var excerpt:String?
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Text(item.date.formatted(date:.abbreviated,time:.standard))
                .font(.caption.weight(.medium)).foregroundStyle(Brand.accent)
            if let excerpt {Text(excerpt).lineLimit(6).lineSpacing(4).textSelection(.enabled)}
            Divider()
        }
        .listRowID("history.preview."+item.url.lastPathComponent)
        .task(id:item.id) {
            let url=item.url
            let value=await Task.detached(priority:.userInitiated) {
                guard let source=try? TextSource.load(TextSource.read(url)) else {return "无法读取所选版本。"}
                return String(source.text.prefix(800))
            }.value
            if !Task.isCancelled {excerpt=value}
        }
    }
}
