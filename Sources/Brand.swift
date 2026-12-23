import SwiftUI

enum Brand {
    static let palette: [String:[String:String]] = {
        guard let url = Bundle.main.url(forResource:"Palette",withExtension:"json"),
              let data = try? Data(contentsOf:url),
              let colors = try? JSONDecoder().decode([String:[String:String]].self,from:data) else {
            preconditionFailure("Missing Palette.json")
        }
        return colors
    }()
    static let sidebarWidth: CGFloat = 248
    static let outlineWidth: CGFloat = 204
    static let controlSize: CGFloat = 30
    static let rowHeight: CGFloat = 34
    static let tabBarHeight: CGFloat = 42
    static let radius: CGFloat = 9
    static let smallRadius: CGFloat = 6
    static let gap: CGFloat = 8
    static let gutter: CGFloat = 16
    static let sheetPadding: CGFloat = 22
    static let sourceMargin: CGFloat = 44
    static let compactMargin: CGFloat = 26
    static let titleSize: CGFloat = 22
    static let helpSize: CGFloat = 12
    static let textSize: CGFloat = 14
    static let iconSize: CGFloat = 15
    static let actionsWidth: CGFloat = 480
    static let toastWidth: CGFloat = 580

    static func rgb(_ hex: String) -> NSColor {
        let hex = UInt32(hex.dropFirst(),radix:16) ?? 0
        return NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:1)
    }
    static func ink(_ key: String) -> NSColor {
        NSColor(name:nil) { appearance in
            let dark = appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
            return rgb(palette[dark ? "dark" : "light"]![key]!)
        }
    }
    static var accent: Color { Color(nsColor:ink("primary")) }
    static var muted: Color { Color(nsColor:ink("muted")) }
    static var line: Color { Color(nsColor:ink("border")) }
}

extension Preferences {
    func resolved(_ scheme: ColorScheme) -> Paper { paper == .auto ? (scheme == .dark ? .dark : .light) : paper }
    var appearance: ColorScheme? {
        if paper == .auto { return nil }
        return paper == .dark ? .dark : .light
    }
    func colors(_ scheme: ColorScheme) -> [String:String] { Brand.palette[resolved(scheme).rawValue]! }
    func color(_ token: String, _ scheme: ColorScheme) -> Color { Color(nsColor:Brand.rgb(colors(scheme)[token]!)) }
}
