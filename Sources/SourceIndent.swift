import Foundation
import JavaScriptCore

/// Use the same block parser, indentation and table rules as the reading editor.
/// Only the bundled script is evaluated. Manuscripts are passed as string data.
@MainActor
enum SourceIndent {
    private static let api:JSValue? = {
        guard let url=Bundle.main.resourceURL?.appendingPathComponent("Reader/indent.js"),
              let script=try? String(contentsOf:url,encoding:.utf8),let context=JSContext() else {return nil}
        context.evaluateScript(script)
        return context.objectForKeyedSubscript("OctoIndent")
    }()

    static func change(_ text:String,selection:NSRange,back:Bool) -> TextEdit? {
        guard selection.location != NSNotFound,NSMaxRange(selection)<=text.utf16.count else {return nil}
        return edit(text,"edit",[text,selection.location,NSMaxRange(selection),back])
    }

    static func tableEnd(_ text:String,at:Int) -> Int? {
        guard at>=0,at<=text.utf16.count,text.contains("|"),
              let result=api?.invokeMethod("tableEnd",withArguments:[text,at]),result.isNumber,
              let offset=result.toNumber()?.intValue,offset>=at,offset<=text.utf16.count else {return nil}
        return offset
    }

    static func table(_ text:String,at:Int,action:String) -> TextEdit? {
        guard at>=0,at<=text.utf16.count else {return nil}
        return edit(text,"tableEdit",[text,at,action])
    }

    private static func edit(_ text:String,_ name:String,_ arguments:[Any]) -> TextEdit? {
        guard let result=api?.invokeMethod(name,withArguments:arguments),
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
