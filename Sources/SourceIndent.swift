import Foundation
import JavaScriptCore

/// Use the same block parser and indentation rules as the reading editor.
/// Only the bundled script is evaluated. Manuscripts are passed as string data.
@MainActor
enum SourceIndent {
    private static let command:JSValue? = {
        guard let url=Bundle.main.resourceURL?.appendingPathComponent("Reader/indent.js"),
              let script=try? String(contentsOf:url,encoding:.utf8),let context=JSContext() else {return nil}
        context.evaluateScript(script)
        return context.objectForKeyedSubscript("OctoIndent")?.forProperty("edit")
    }()

    static func change(_ text:String,selection:NSRange,back:Bool) -> TextEdit? {
        guard selection.location != NSNotFound,NSMaxRange(selection)<=text.utf16.count,
              let result=command?.call(withArguments:[text,selection.location,NSMaxRange(selection),back]),
              !result.isNull,!result.isUndefined,
              let fields=result.toDictionary(),
              let start=fields["start"] as? Int,let end=fields["end"] as? Int,
              let value=fields["value"] as? String,
              let anchor=fields["anchor"] as? Int,let head=fields["head"] as? Int,
              start>=0,end>=start,end<=text.utf16.count,
              anchor>=0,head>=anchor,head<=text.utf16.count-(end-start)+value.utf16.count else { return nil }
        return TextEdit(range:NSRange(location:start,length:end-start),value:value,
                        selection:NSRange(location:anchor,length:head-anchor))
    }
}
