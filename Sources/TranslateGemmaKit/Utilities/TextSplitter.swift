import Foundation

public struct TextChunk {
    public let text: String
    public let separator: String
}

public class TextSplitter {
    private static let charClass: [UInt8] = (0..<256).map { $0 >= 0x80 ? 2 : (($0 == 0x0A || $0 == 0x2E || $0 == 0x21 || $0 == 0x3F) ? 1 : 0) }

    public static func split(text: String, maxChunkLength: Int = 1000) -> [TextChunk] {
        guard maxChunkLength > 0, text.utf8.count > maxChunkLength else { return [TextChunk(text: text, separator: "")] }
        var str = text
        return str.withUTF8 { buf in
            let n = buf.count; guard let b = buf.baseAddress else { return [TextChunk(text: text, separator: "")] }
            var chunks: [TextChunk] = []; chunks.reserveCapacity(max(4, n / max(1, maxChunkLength) &+ 1))
            @inline(__always) func fastSlice(_ s: Int, _ e: Int) -> String {
                let len = e &- s; guard len > 0 else { return "" }
                return String(unsafeUninitializedCapacity: len) { memcpy($0.baseAddress!, b.advanced(by: s), len); return len }
            }
            @inline(__always) func isCJKBreak(_ i: Int) -> Bool {
                i &+ 2 < n && ((b[i] == 0xE3 && b[i &+ 1] == 0x80 && b[i &+ 2] == 0x82) || (b[i] == 0xEF && b[i &+ 1] == 0xBC && (b[i &+ 2] == 0x81 || b[i &+ 2] == 0x9F)))
            }
            return charClass.withUnsafeBufferPointer { tbl in
                let t = tbl.baseAddress!
                var curS = 0, curTE = 0, curSE = 0, curC = 0, curSC = 0, hasCur = false, i = 0
                while i < n {
                    let pS = i; var pC = 0
                    while i < n {
                        let r0 = i; while i < n && t[Int(b[i])] == 0 { i &+= 1 }; pC &+= i &- r0
                        if i >= n || t[Int(b[i])] == 1 || isCJKBreak(i) { break }
                        if (b[i] & 0xC0) != 0x80 { pC &+= 1 }; i &+= 1
                    }
                    let sS = i; var sC = 0
                    if i < n {
                        if b[i] == 0x0A { while i < n && b[i] == 0x0A { sC &+= 1; i &+= 1 } }
                        else {
                            while i < n {
                                let x = b[i]
                                if x == 0x2E || x == 0x21 || x == 0x3F { sC &+= 1; i &+= 1 }
                                else if isCJKBreak(i) { sC &+= 1; i &+= 3 }
                                else { break }
                            }
                            while i < n && (b[i] == 0x20 || b[i] == 0x09 || b[i] == 0x0D || b[i] == 0x0A) { sC &+= 1; i &+= 1 }
                        }
                    }
                    let sE = i
                    if hasCur && curTE > curS && curC &+ pC &+ sC > maxChunkLength {
                        chunks.append(TextChunk(text: fastSlice(curS, curTE), separator: fastSlice(curTE, curSE)))
                        curS = pS; curTE = sS; curSE = sE; curC = pC; curSC = sC
                    } else if !hasCur {
                        curS = pS; curTE = sS; curSE = sE; curC = pC; curSC = sC; hasCur = true
                    } else {
                        curC &+= curSC &+ pC; curTE = sS; curSE = sE; curSC = sC
                    }
                }
                if hasCur && curSE > curS { chunks.append(TextChunk(text: fastSlice(curS, curTE), separator: fastSlice(curTE, curSE))) }
                return chunks
            }
        }
    }
}
