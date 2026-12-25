import SwiftUI

private let palette:[(String,Color)] = [
    ("蓝色",.blue),("青色",.teal),("紫色",.purple),("橙色",.orange),
    ("绿色",.green),("红色",.red),("粉色",.pink),("灰色",.gray)
]

extension TabGroup where Member == UUID {
    var color:Color { palette.indices.contains(tint) ? palette[tint].1 : .blue }
    var labelWidth:CGFloat {
        let text=(name as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:12,weight:.semibold)])
        return min(165,max(64,ceil(text.width)+38+(folded ? 24:0)))
    }
}

struct GroupDraft:Identifiable {
    let id:UUID
    let creating:Bool
    var name:String
    var tint:Int
    var tabs:[UUID] = []
}

struct GroupEditor:View {
    @ObservedObject var app:Workspace
    @State var draft:GroupDraft
    @Environment(\.dismiss) var dismiss
    @FocusState private var focused:Bool
    private var name:String { draft.name.trimmingCharacters(in:.whitespacesAndNewlines) }
    private func confirm() {
        guard !name.isEmpty else {return}
        if draft.creating {
            app.createGroup(for:draft.tabs.isEmpty ? [draft.id]:draft.tabs,name:name,tint:draft.tint)
        } else {
            app.editGroup(draft.id,name:name,tint:draft.tint)
        }
        dismiss()
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Text(draft.creating ? "新建标签页分组":"编辑标签页分组").font(.headline)
            TextField("分组名称",text:$draft.name).paperField($focused).onSubmit(confirm)
            HStack(spacing:7) {
                ForEach(palette.indices,id:\.self) { i in
                    let (name,color)=palette[i]
                    Button {draft.tint=i} label:{
                        Circle().fill(color).frame(width:17,height:17).padding(3)
                            .overlay {Circle().stroke(color,lineWidth:draft.tint==i ? 1.6:0)}
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(name).accessibilityLabel(name)
                        .accessibilityAddTraits(draft.tint==i ? .isSelected:[])
                        .motion(Motion.hover,value:draft.tint)
                }
            }
            HStack {
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button(draft.creating ? "创建":"完成",action:confirm).keyboardShortcut(.defaultAction).disabled(name.isEmpty)
            }
        }.padding(16).onAppear {focused=true}
    }
}

struct GroupMenu:View {
    @ObservedObject var app:Workspace
    let id:UUID
    let tabs:[UUID]
    @Binding var draft:GroupDraft?
    var body:some View {
        Menu(tabs.count>1 ? "将 \(tabs.count) 个标签页添加到分组":"将标签页添加到分组",systemImage:"rectangle.3.group") {
            Button("新建分组…",systemImage:"plus") {
                let n=app.tabGroups.count
                var number=n+1
                while app.tabGroups.contains(where:{$0.name=="分组 \(number)"}) {number+=1}
                draft=GroupDraft(id:id,creating:true,name:"分组 \(number)",tint:n % palette.count,tabs:tabs)
            }
            if !app.tabGroups.isEmpty {Divider()}
            ForEach(app.tabGroups) { group in
                let included=tabs.allSatisfy(group.members.contains)
                Button {
                    app.placeTab(id,relativeTo:group.id,at:.inside,selection:tabs)
                } label:{
                    Label(group.name,systemImage:included ? "checkmark":"circle.fill")
                        .foregroundStyle(group.color)
                }.disabled(included)
            }
        }
        if tabs.contains(where:{app.group(of:$0) != nil}) {
            Button("从分组中移除",systemImage:"rectangle.portrait.and.arrow.right") {app.removeFromGroups(tabs)}
        }
    }
}

struct GroupTitle:View {
    @ObservedObject var app:Workspace
    let group:TabGroup<UUID>
    @Binding var draft:GroupDraft?
    @State private var hover=false
    private var selected:Bool {group.folded && app.active.map{group.members.contains($0.id)} == true}
    var body:some View {
        Button {
            app.toggleGroup(group.id)
        } label:{
            HStack(spacing:5) {
                Image(systemName:"chevron.right").font(.system(size:9,weight:.bold)).disclosureRotation(!group.folded)
                Text(group.name).lineLimit(1).truncationMode(.tail)
                if group.folded {
                    Text("\(group.members.count)").monospacedDigit().font(.system(size:11,weight:.medium))
                        .foregroundStyle(.secondary).fixedSize()
                }
            }.font(.system(size:12,weight:.semibold))
                .padding(.horizontal,8).frame(height:24)
                .background(group.color.opacity(hover ? 0.28:0.17),in:.rect(cornerRadius:7))
                .overlay { RoundedRectangle(cornerRadius:7).stroke(group.color.opacity(selected ? 1:0.55),lineWidth:selected ? 1.8:0.9) }
                .frame(width:group.labelWidth,height:35).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0}
            .help("\(group.name) · \(group.members.count) 个标签页，点按\(group.folded ? "展开":"收起")，右键编辑分组")
            .accessibilityLabel("\(group.folded ? "展开":"收起")分组 \(group.name)")
            .motion(Motion.hover,value:hover)
            .contextMenu {
                Button("编辑分组…",systemImage:"pencil") {
                    draft=GroupDraft(id:group.id,creating:false,name:group.name,tint:group.tint)
                }
                Button(group.folded ? "展开分组":"收起分组"){app.toggleGroup(group.id)}
                Divider()
                ForEach(app.docs.filter{group.members.contains($0.id)}) { doc in
                    Button {app.activate(doc)} label:{
                        Label(app.tabTitle(doc),systemImage:app.active===doc ? "checkmark":"doc.text")
                    }
                }
                Divider()
                Button("取消分组"){app.dissolveGroup(group.id)}
            }
    }
}
