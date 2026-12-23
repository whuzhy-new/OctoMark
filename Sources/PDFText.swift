import Foundation
import Compression
import PDFKit

/// Quartz can map a PingFang glyph shared by e.g. 文 / ⽂ to the Kangxi radical.
/// Correct that subset of the generated ToUnicode tables for Chinese search and copy.
/// Operates only on the classic xref output we just created. No imported PDF is parsed.
enum PDFText {
    static func searchable(_ data:Data, source:String, pageCount:Int) -> Data {
        let radicals = Set(source.unicodeScalars.filter { (0x2e80...0x2fd5).contains($0.value) })
        let tail = String(decoding:data.suffix(1024),as:UTF8.self)
        guard let at = tail.range(of:"startxref",options:.backwards),
              let n = tail[at.upperBound...].split(whereSeparator:\.isWhitespace).first,
              let offset = Int(n), offset>0, offset<data.count else { return data }
        let index = String(decoding:data[offset...],as:UTF8.self)
        guard index.hasPrefix("xref\n0 "),let start = index.range(of:"trailer\n"),
              let stop = index.range(of:"startxref",options:.backwards),start.upperBound<stop.lowerBound else {return data}
        let table = index[..<start.lowerBound].split(separator:"\n")
        guard table.count>=3, let count = Int(table[1].dropFirst(2)),count==table.count-2 else {return data}
        let trailer = index[start.upperBound..<stop.lowerBound].trimmingCharacters(in:.whitespacesAndNewlines)
        guard trailer.hasPrefix("<<"),trailer.hasSuffix(">>"),!trailer.contains("/Prev") else {return data}
        var patch = Data()
        var entries:[(Int,Int)] = []
        for id in 1..<count {
            let row = table[id+2]
            guard row.contains(" n"), let number = Int(row.prefix(10)), number>0, number<offset else { continue }
            let header = String(decoding:data[number..<min(number+140,offset)],as:UTF8.self)
            guard header.hasPrefix("\(id) 0 obj\n<< /Length "),let filter = header.range(of:" /Filter /FlateDecode >>\nstream\n"),
                  let size = Int(header[header.index(header.startIndex,offsetBy:"\(id) 0 obj\n<< /Length ".count)..<filter.lowerBound]),
                  size>=12,size<=262144 else {continue}
            let pos = number + header[..<filter.upperBound].utf8.count
            guard pos+size<=offset else {continue}
            let stream = data.subdata(in:pos..<pos+size)
            guard let cmap = inflate(stream),cmap.hasPrefix("/CIDInit /ProcSet"),
                  let adjusted = normalize(cmap,except:radicals) else {continue}
            entries.append((id,data.count+patch.count))
            patch.append(Data("\(id) 0 obj\n<< /Length \(adjusted.utf8.count) >>\nstream\n\(adjusted)\nendstream\nendobj\n".utf8))
        }
        guard !entries.isEmpty else {return data}
        let next = data.count+patch.count
        var text = "xref\n"
        for (id,position) in entries {
            text += "\(id) 1\n" + String(format:"%010ld 00000 n \n",position)
        }
        text += "trailer\n\(trailer.dropLast(2)) /Prev \(offset) >>\nstartxref\n\(next)\n%%EOF\n"
        patch.append(Data(text.utf8))
        let result = data + patch
        guard PDFDocument(data:result)?.pageCount==pageCount else {return data}
        return result
    }

    private static func inflate(_ input:Data) -> String? {
        // Quartz writes zlib streams. The Compression framework reads DEFLATE payloads.
        let capacity = min(1024*1024,max(8192,input.count*20))
        var buf = [UInt8](repeating:0,count:capacity)
        let len = input.withUnsafeBytes { raw in
            compression_decode_buffer(&buf,capacity,raw.bindMemory(to:UInt8.self).baseAddress!+2,raw.count-6,nil,COMPRESSION_ZLIB)
        }
        guard len>0,len<capacity,buf[0]==47 else {return nil}
        return String(bytes:buf.prefix(len),encoding:.ascii)
    }

    // CJKRadicals.txt (Unicode 18). See Resources/Unicode-License.txt.
    private static let supplements:[UInt32:UInt32] = [
        0x2EA6:0x4E2C, 0x2EB0:0x7E9F, 0x2EC5:0x89C1, 0x2EC8:0x8BA0,
        0x2EC9:0x8D1D, 0x2ECB:0x8F66, 0x2ED0:0x9485, 0x2ED3:0x957F,
        0x2ED4:0x95E8, 0x2ED9:0x97E6, 0x2EDA:0x9875, 0x2EDB:0x98CE,
        0x2EDC:0x98DE, 0x2EE0:0x9963, 0x2EE2:0x9A6C, 0x2EE5:0x9C7C,
        0x2EE6:0x9E1F, 0x2EE7:0x5364, 0x2EE8:0x9EA6, 0x2EE9:0x9EC4,
        0x2EEA:0x9EFE, 0x2EEC:0x9F50, 0x2EEB:0x6589, 0x2EEE:0x9F7F,
        0x2EED:0x6B6F, 0x2EF0:0x9F99, 0x2EEF:0x7ADC, 0x2EF3:0x9F9F,
        0x2EF2:0x4E80
    ]
    private static let single = try! NSRegularExpression(pattern:#"(?im)^(<[0-9a-f]+>)\1<(2[ef][0-9a-f]{2})>$"#)
    private static func normalize(_ value:String,except explicit:Set<Unicode.Scalar>) -> String? {
        let s = NSMutableString(string:value)
        let matches = single.matches(in:value,range:NSRange(location:0,length:s.length))
        var changed = false
        for match in matches.reversed() {
            let target = match.range(at:2)
            guard let code = UInt32(s.substring(with:target),radix:16),code<=0x2fd5,
                  let scalar = Unicode.Scalar(code),!explicit.contains(scalar),
                  let normal = supplements[code].flatMap({Unicode.Scalar($0)}) ?? String(scalar).precomposedStringWithCompatibilityMapping.unicodeScalars.first,
                  normal != scalar, normal.value<=0xffff else {continue}
            s.replaceCharacters(in:target,with:String(format:"%04x",normal.value))
            changed = true
        }
        return changed ? s as String:nil
    }
}
