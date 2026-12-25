import SwiftUI

struct ReadingStyle: Decodable, Identifiable {
    let id: String
    let title: String
    let group: String

    static let all: [Self] = {
        guard let url = Bundle.main.url(forResource:"ReadingStyles",withExtension:"json"),
              let data = try? Data(contentsOf:url),
              let styles = try? JSONDecoder().decode([Self].self,from:data),
              !styles.isEmpty else {preconditionFailure("Missing ReadingStyles.json")}
        return styles
    }()
    static let groups = all.map(\.group).reduce(into:[String]()) { list,name in
        if list.last != name { list.append(name) }
    }
}

extension Preferences {
    var renderStyle: ReadingStyle {
        ReadingStyle.all.first { $0.id == renderStyleID } ?? ReadingStyle.all[0]
    }
}

// The picker shows actual WebKit output. Slice each bundled contact sheet once,
// sharing the thumbnails between the toolbar and Settings.
@MainActor private enum StyleSamples {
    static let columns = 3
    private static var cache = [Paper:[String:CGImage]]()

    static func image(_ style: ReadingStyle, on paper: Paper) -> CGImage? {
        if let samples = cache[paper] { return samples[style.id] }
        guard let url = Bundle.main.url(forResource:"Styles-"+paper.rawValue,withExtension:"png"),
              let atlas = NSImage(contentsOf:url)?.cgImage(forProposedRect:nil,context:nil,hints:nil) else {return nil}
        let rows = (ReadingStyle.all.count + columns - 1) / columns
        let w = atlas.width / columns, h = atlas.height / rows
        var samples = [String:CGImage]()
        for (index,entry) in ReadingStyle.all.enumerated() {
            samples[entry.id] = atlas.cropping(to:CGRect(x:index % columns * w,y:index / columns * h,width:w,height:h))
        }
        cache[paper] = samples
        return samples[style.id]
    }
}

struct StyleGallery: View {
    @Binding var preferences: Preferences
    let back: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hover: String?
    @FocusState private var focused: String?

    var body: some View {
        VStack(spacing:Brand.gap) {
            Text("渲染风格").font(.headline)
                .frame(maxWidth:.infinity).frame(height:Brand.controlSize)
                .overlay(alignment:.leading) {
                    Button(action:back) {
                        Label("返回",systemImage:"chevron.left")
                            .frame(height:Brand.controlSize).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(Brand.accent).keyboardShortcut(.cancelAction)
                }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment:.leading,spacing:Brand.gutter) {
                        ForEach(ReadingStyle.groups,id:\.self) { group in
                            VStack(alignment:.leading,spacing:Brand.gap) {
                                Text(group).font(.system(size:Brand.helpSize,weight:.medium))
                                    .foregroundStyle(Brand.muted).accessibilityAddTraits(.isHeader)
                                grid(group)
                            }
                        }
                    }
                    .padding(.horizontal,2).padding(.vertical,Brand.gap)
                }
                .task {
                    await Task.yield()
                    let style = preferences.renderStyle
                    if style.group != ReadingStyle.groups.first { scroll.scrollTo(style.id,anchor:.center) }
                    focused = style.id
                }
                .onChange(of:focused) { _, id in
                    if let id { scroll.scrollTo(id) }
                }
            }
        }
        .onExitCommand(perform:back)
    }

    private func grid(_ group:String) -> some View {
        let styles = ReadingStyle.all.filter { $0.group == group }
        let columns = StyleSamples.columns
        return Grid(horizontalSpacing:Brand.gap,verticalSpacing:Brand.gap) {
            ForEach(Array(stride(from:0,to:styles.count,by:columns)),id:\.self) { row in
                GridRow {
                    ForEach(styles[row..<min(row+columns,styles.count)]) { style in
                        tile(style).id(style.id)
                    }
                }
            }
        }
    }

    private func move(_ direction:MoveCommandDirection,from style:ReadingStyle) {
        guard let index = ReadingStyle.all.firstIndex(where:{$0.id == style.id}) else {return}
        let target:Int
        switch direction {
        case .left: target = index - 1
        case .right: target = index + 1
        case .up: target = index - StyleSamples.columns
        case .down: target = index + StyleSamples.columns
        @unknown default: return
        }
        if ReadingStyle.all.indices.contains(target) { focused = ReadingStyle.all[target].id }
    }

    private func tile(_ style:ReadingStyle) -> some View {
        let selected = preferences.renderStyle.id == style.id
        let browsing = focused == style.id && !selected
        let shape = RoundedRectangle(cornerRadius:Brand.radius,style:.continuous)
        let paper = preferences.resolved(scheme)
        return Button {
            focused = style.id
            preferences.renderStyleID = style.id
        } label: {
            VStack(spacing:Brand.gap/2) {
                Group {
                    if let sample = StyleSamples.image(style,on:paper) {
                        Image(decorative:sample,scale:1.5).resizable().scaledToFit()
                    } else { Text("Aa 书页").font(.headline).frame(maxWidth:.infinity) }
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(selected ? Brand.accent : browsing || hover == style.id ? Brand.muted : Color.secondary.opacity(0.32),
                                             lineWidth:selected || browsing ? 2 : 1))
                HStack(spacing:Brand.gap/2) {
                    if selected {Image(systemName:"checkmark").font(.caption.weight(.bold))}
                    Text(style.title).lineLimit(1).underline(browsing)
                }
                .font(.system(size:Brand.helpSize,weight:selected ? .semibold : .regular))
                .foregroundStyle(selected ? Brand.accent : .primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .focusable(true,interactions:.edit)
        .focused($focused,equals:style.id)
        .focusEffectDisabled()
        .onMoveCommand { move($0,from:style) }
        .onKeyPress(keys:[.return,.space]) { _ in
            preferences.renderStyleID = style.id
            return .handled
        }
        .onHover { over in
            if over {hover = style.id} else if hover == style.id {hover = nil}
        }
        .motion(Motion.tab,value:selected).motion(Motion.hover,value:hover == style.id)
    }
}
