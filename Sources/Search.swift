import SwiftUI

struct CommandItem: Identifiable {
    var name:String
    var icon:String
    var shortcut:String
    var run:()->Void
    var id:String { name }
    init(_ name:String,_ icon:String,_ shortcut:String = "",run:@escaping ()->Void) {
        self.name = name
        self.icon = icon
        self.shortcut = shortcut
        self.run = run
    }
}

extension Workspace {
    var actions: [CommandItem] {
        var a:[CommandItem] = [
            .init("新建文稿","square.and.pencil","⌘N"){self.newDocument()},
            .init("打开文件","folder","⌘O"){self.chooseFiles()},
            .init("打开文件夹","folder.badge.plus","⇧⌘O"){self.chooseFiles(folder:true)},
            .init("搜索文稿","magnifyingglass","⌘K"){self.modal = .search},
            .init("切换侧栏","sidebar.left","⌃⌘S"){self.sidebar.toggle()},
            .init("设置","gearshape","⌘,"){self.modal = .preferences},
            .init("快捷键","keyboard","⌘/"){self.modal = .shortcuts}
        ]
        if !closedTabs.isEmpty { a.append(.init("恢复关闭的标签页","arrow.uturn.backward","⇧⌘T"){self.reopenTab()}) }
        if let d = active {
            a += [
                .init("编辑模式","square.and.pencil","⌘1"){self.setMode(.edit)},
                .init("分屏预览","rectangle.split.2x1","⌘2"){self.setMode(.split)},
                .init("阅读模式","book","⌘3"){self.setMode(.read)},
                .init("保存文稿","square.and.arrow.down","⌘S"){self.save(d)},
                .init("另存为","doc.badge.plus","⇧⌘S"){self.saveCopy(d)},
                .init("重命名文稿","pencil"){self.askRename(d.url)},
                .init("查找","magnifyingglass","⌘F"){self.beginFind()},
                .init("查找与替换","text.magnifyingglass","⌥⌘F"){self.beginFind(replace:true)},
                .init(favorites.contains(d.url.path) ? "取消星标" : "添加星标","star","⌘D"){self.toggleStar(d.url)},
                .init("切换大纲","sidebar.right","⌥⌘O"){self.showsOutline.toggle()},
                .init(focus ? "退出专注模式" : "进入专注模式","arrow.up.left.and.arrow.down.right","⇧⌘F"){self.focus.toggle()},
                .init("切换深色模式","moon"){self.prefs.paper = self.prefs.paper == .dark ? .light : .dark},
                .init("文稿统计","chart.bar"){self.modal = .statistics},
                .init("版本历史","clock.arrow.circlepath"){self.modal = .history},
                .init("在 Finder 中显示","folder"){self.reveal(d.url)},
                .init("插入图片","photo"){self.pickImage(d)},
                .init("插入表格","tablecells"){self.modal = .table},
                .init("插入代码块","chevron.left.forwardslash.chevron.right"){self.format(.codeBlock)},
                .init("插入公式","function"){self.format(.math)},
                .init("导出 PDF","doc.richtext"){self.export(d,as:.pdf)},
                .init("导出 HTML","globe"){self.export(d,as:.html)},
                .init("转换为飞书文档","doc.badge.arrow.up"){self.convertToFeishu(d)},
                .init("复制富文本","doc.on.clipboard"){self.export(d,as:.rich)}
            ]
        }
        return a
    }
}
struct QuickOpen:View {
    @ObservedObject var app:Workspace
    let commands:Bool
    @State private var query = ""
    @State private var hits:[SearchHit] = []
    @State private var selected = 0
    @State private var searching = false
    @FocusState private var focused:Bool
    private var items:[CommandItem] {
        if commands { return app.actions.filter { query.isEmpty || $0.name.localizedStandardContains(query) } }
        return hits.map { hit in
            CommandItem(hit.url.stem,hit.line == -1 ? "doc.text" : "text.alignleft",hit.detail) {
                if let doc = app.open(hit.url),hit.line >= 0 {
                    doc.jump(line:hit.line,select:true)
                }
            }
        }
    }
    var body:some View {
        let rows = items
        VStack(spacing:0) {
            HStack(spacing:11) {
                Image(systemName:commands ? "command" : "magnifyingglass").foregroundStyle(Brand.muted)
                TextField(commands ? "搜索命令" : "搜索文件名和正文",text:$query)
                    .textFieldStyle(.plain).font(.system(size:17)).focused($focused)
                    .onSubmit{invoke(selected,in:rows)}
                if searching { ProgressView().controlSize(.small) }
                ToolButton("xmark","关闭  Esc",size:24){app.modal = nil}.keyboardShortcut(.cancelAction)
            }.padding(.horizontal,20).frame(height:62)
            Divider()
            if rows.isEmpty {
                ContentUnavailableView {
                    Label(searching ? "正在搜索" : query.isEmpty ? "还没有文稿" : "没有匹配结果",systemImage:commands ? "command" : "magnifyingglass")
                } description:{
                    if !query.isEmpty && !searching { Text("试试更短的关键词。") }
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:3) {
                            ForEach(Array(rows.enumerated()),id:\.offset) { i,item in
                                Button { invoke(i,in:rows) } label: {
                                    HStack(spacing:12) {
                                        Image(systemName:item.icon).foregroundStyle(i == selected ? Brand.accent : Brand.muted)
                                            .font(.system(size:16)).frame(width:22)
                                            .motion(Motion.hover,value:i == selected)
                                        VStack(alignment:.leading,spacing:3) {
                                            Text(item.name).font(.system(size:14,weight:.medium)).lineLimit(1)
                                            if !commands { Text(item.shortcut).font(.callout).foregroundStyle(Brand.muted).lineLimit(1) }
                                        }
                                        Spacer()
                                        if commands { Text(item.shortcut).font(.callout).foregroundStyle(Brand.muted) }
                                        else if hits.indices.contains(i),hits[i].line>=0 {
                                            Text("第 \(hits[i].line+1) 行").font(.caption).foregroundStyle(Brand.muted)
                                        }
                                    }.padding(.horizontal,12).frame(height:commands ? 39 : 53)
                                        .background {
                                            RoundedRectangle(cornerRadius:Brand.radius)
                                                .fill(i == selected ? Brand.accent.opacity(0.12) : .clear)
                                                .motion(Motion.hover,value:i == selected)
                                        }
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).id(i)
                                    .onHover { if $0 { selected = i } }
                            }
                        }.padding(9)
                    }.onChange(of:selected) { proxy.scrollTo(selected) }
                }
            }
        }
        .frame(width:555,height:394)
        .onAppear{focused = true}
        .onChange(of:query){selected = 0}
        .onMoveCommand { direction in
            if !rows.isEmpty {
                if direction == .up {selected = (selected+rows.count-1)%rows.count}
                if direction == .down {selected = (selected+1)%rows.count}
            }
        }
        .task(id:query) {
            guard !commands else { return }
            let term = query
            let urls = app.allURLs
            let buffers = Dictionary(uniqueKeysWithValues:app.docs.map{($0.url.path,$0.text)})
            searching = true
            if !term.isEmpty { try? await Task.sleep(nanoseconds:100_000_000) }
            guard !Task.isCancelled else { return }
            let search = Task.detached(priority:.userInitiated) {
                Library.matches(term,files:urls,buffers:buffers,cancelled:{Task.isCancelled})
            }
            let result = await withTaskCancellationHandler(operation:{ await search.value },onCancel:{search.cancel()})
            if !Task.isCancelled && query == term { hits = result;selected = 0;searching = false }
        }
    }
    func invoke(_ index:Int,in items:[CommandItem]) {
        guard items.indices.contains(index),!searching else { return }
        let selected = items[index]
        app.modal = nil
        DispatchQueue.main.asyncAfter(deadline:.now()+0.16) { selected.run() }
    }
}
