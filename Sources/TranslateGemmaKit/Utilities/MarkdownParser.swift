import Foundation

enum MarkdownChunk {
    case text(String, [String: String])
    case code(String)
    case syntax(String)
}

@inline(__always) private func fastUTF8(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int) -> String {
    let len = e &- s
    guard len > 0 else { return "" }
    return String(unsafeUninitializedCapacity: len) { memcpy($0.baseAddress!, b.advanced(by: s), len); return len }
}

class MarkdownParser {
    private static let phTags = (0..<64).map { "<ph id=\"\($0)\"/>" }
    private static let phBytes = phTags.map { Array($0.utf8) }

    func parseForTranslation(content: String) -> [MarkdownChunk] {
        var str = content
        return str.withUTF8 { buf in
            let n = buf.count; guard let b = buf.baseAddress else { return [.syntax("")] }
            var chunks: [MarkdownChunk] = []; chunks.reserveCapacity(max(16, n >> 4))
            var scratch: [UInt8] = []; scratch.reserveCapacity(256)
            var inCode = false, fenceByte: UInt8 = 0, inYaml = false, lineIdx = 0, pos = 0

            while pos <= n {
                var end = pos; while end < n && b[end] != 0x0A { end &+= 1 }
                let hasNL = end < n, nextPos = hasNL ? end &+ 1 : n &+ 1
                let lineEnd = (end > pos && b[end &- 1] == 0x0D) ? end &- 1 : end
                let sufEnd = hasNL ? end &+ 1 : end
                let (ts, te) = trimWS(b, pos, lineEnd)
                defer { pos = nextPos; lineIdx &+= 1 }

                let isDash3 = te &- ts == 3 && b[ts] == 0x2D && b[ts &+ 1] == 0x2D && b[ts &+ 2] == 0x2D
                if lineIdx == 0 && isDash3 { inYaml = true; chunks.append(.syntax(fastUTF8(b, pos, sufEnd))); continue }
                if inYaml { chunks.append(.syntax(fastUTF8(b, pos, sufEnd))); if isDash3 { inYaml = false }; continue }

                if !inCode && te &- ts >= 3 && ((b[ts] == 0x60 && b[ts &+ 1] == 0x60 && b[ts &+ 2] == 0x60) || (b[ts] == 0x7E && b[ts &+ 1] == 0x7E && b[ts &+ 2] == 0x7E)) {
                    inCode = true; fenceByte = b[ts]; chunks.append(.code(fastUTF8(b, pos, sufEnd))); continue
                }
                if inCode {
                    chunks.append(.code(fastUTF8(b, pos, sufEnd)))
                    if te &- ts >= 3 && b[ts] == fenceByte && b[ts &+ 1] == fenceByte && b[ts &+ 2] == fenceByte { inCode = false }
                    continue
                }
                let indented = (lineEnd &- pos >= 4 && b[pos] == 0x20 && b[pos &+ 1] == 0x20 && b[pos &+ 2] == 0x20 && b[pos &+ 3] == 0x20) || (lineEnd > pos && b[pos] == 0x09)
                if indented {
                    if ts == te { chunks.append(.syntax(fastUTF8(b, pos, sufEnd))) }
                    else if isBlockSyntax(b, ts, te) { processLine(b, pos, ts, te, lineEnd, sufEnd, &scratch, &chunks) }
                    else { chunks.append(.code(fastUTF8(b, pos, sufEnd))) }
                    continue
                }
                processLine(b, pos, ts, te, lineEnd, sufEnd, &scratch, &chunks)
            }
            return chunks
        }
    }

    func assemble(chunks: [MarkdownChunk], translatedTexts: [String]) -> String {
        var out = ""; out.reserveCapacity(chunks.count * 16)
        var ti = 0
        for c in chunks {
            switch c {
            case .text: if ti < translatedTexts.count { out += translatedTexts[ti]; ti &+= 1 }
            case .code(let s), .syntax(let s): out += s
            }
        }
        return out
    }

    @inline(__always) private func trimWS(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int) -> (Int, Int) {
        var a = s, z = e
        while a < z && (b[a] == 0x20 || b[a] == 0x09) { a &+= 1 }
        while z > a && (b[z &- 1] == 0x20 || b[z &- 1] == 0x09) { z &-= 1 }
        return (a, z)
    }
    @inline(__always) private func isThematicBreak(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int) -> Bool {
        guard s < e else { return false }
        let c = b[s]; guard c == 0x2D || c == 0x2A || c == 0x5F else { return false }
        var cnt = 0, i = s
        while i < e { let x = b[i]; if x == c { cnt &+= 1 } else if x != 0x20 && x != 0x09 { return false }; i &+= 1 }
        return cnt >= 3
    }
    @inline(__always) private func orderedListEnd(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int, reqSpace: Bool) -> Int? {
        var i = s; while i < e && b[i] >= 0x30 && b[i] <= 0x39 { i &+= 1 }
        guard i > s && i < e && b[i] == 0x2E else { return nil }; i &+= 1
        let sp = i; while i < e && (b[i] == 0x20 || b[i] == 0x09) { i &+= 1 }
        return (!reqSpace || i > sp) ? i : nil
    }
    @inline(__always) private func isBlockSyntax(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int) -> Bool {
        guard s < e else { return false }
        let c = b[s]
        return c == 0x23 || c == 0x3E || c == 0x7C || c == 0x2D || c == 0x2A || c == 0x2B || orderedListEnd(b, s, e, reqSpace: false) != nil || isThematicBreak(b, s, e)
    }
    @inline(__always) private func isHTMLBlock(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int) -> Bool {
        guard e &- s >= 3 && b[s] == 0x3C && b[e &- 1] == 0x3E else { return false }
        var i = s &+ 1; if i < e && b[i] == 0x2F { i &+= 1 }
        let t0 = i
        while i < e &- 1 { let x = b[i]; if (x >= 0x41 && x <= 0x5A) || (x >= 0x61 && x <= 0x7A) || (x >= 0x30 && x <= 0x39) || x == 0x5F { i &+= 1 } else { break } }
        guard i > t0 else { return false }
        while i < e &- 1 { if b[i] == 0x3E { return false }; i &+= 1 }
        return true
    }
    @inline(__always) private func isTableAlignment(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int) -> Bool {
        var i = s, cells = 0; if i < e && b[i] == 0x7C { i &+= 1 }
        while i < e {
            while i < e && (b[i] == 0x20 || b[i] == 0x09) { i &+= 1 }
            let d0 = i; while i < e && (b[i] == 0x3A || b[i] == 0x2D) { i &+= 1 }
            guard i > d0 else { return cells > 0 && i == e }; cells &+= 1
            while i < e && (b[i] == 0x20 || b[i] == 0x09) { i &+= 1 }
            if i < e { guard b[i] == 0x7C else { return false }; i &+= 1 }
        }
        return cells > 0
    }

    private func processLine(_ b: UnsafePointer<UInt8>, _ pos: Int, _ ts: Int, _ te: Int, _ lineEnd: Int, _ sufEnd: Int, _ scratch: inout [UInt8], _ chunks: inout [MarkdownChunk]) {
        if ts == te || isThematicBreak(b, ts, te) || isHTMLBlock(b, ts, te) { chunks.append(.syntax(fastUTF8(b, pos, sufEnd))); return }
        if memchr(b.advanced(by: ts), 0x7C, te &- ts) != nil {
            if isTableAlignment(b, ts, te) { chunks.append(.syntax(fastUTF8(b, pos, sufEnd))); return }
            if b[ts] == 0x7C {
                var cs = pos, i = pos
                while i <= lineEnd {
                    if i == lineEnd || b[i] == 0x7C {
                        if cs > pos { chunks.append(.syntax("|")) }
                        if i > cs {
                            let (a, z) = trimWS(b, cs, i)
                            if a > cs { chunks.append(.syntax(fastUTF8(b, cs, a))) }
                            if a < z { processInline(b, a, z, &scratch, &chunks) }
                            if z < i && i > a { chunks.append(.syntax(fastUTF8(b, z, i))) }
                        }
                        cs = i &+ 1
                    }
                    i &+= 1
                }
                chunks.append(.syntax(fastUTF8(b, lineEnd, sufEnd))); return
            }
        }
        let c = b[ts]; var cs: Int? = nil
        if c == 0x23 { var i = ts; while i < te && b[i] == 0x23 { i &+= 1 }; while i < te && b[i] == 0x20 { i &+= 1 }; cs = i }
        else if c == 0x3E { var i = ts &+ 1; while i < te && b[i] == 0x20 { i &+= 1 }; cs = i }
        else if (c == 0x2D || c == 0x2A || c == 0x2B) && ts &+ 1 < te && b[ts &+ 1] == 0x20 { var i = ts &+ 1; while i < te && b[i] == 0x20 { i &+= 1 }; cs = i }
        else if let ol = orderedListEnd(b, ts, te, reqSpace: true) { cs = ol }

        if let s = cs {
            chunks.append(.syntax(fastUTF8(b, pos, s)))
            processInline(b, s, te, &scratch, &chunks)
            chunks.append(.syntax(fastUTF8(b, te, sufEnd)))
        } else {
            processInline(b, pos, lineEnd, &scratch, &chunks)
            chunks.append(.syntax(fastUTF8(b, lineEnd, sufEnd)))
        }
    }

    private func processInline(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int, _ scratch: inout [UInt8], _ chunks: inout [MarkdownChunk]) {
        var i = s, last = s, phIdx = 0, hasMatch = false, phs: [String: String] = [:]
        while i < e {
            let x = b[i]; var mEnd = -1
            if x == 0x60, let p = memchr(b.advanced(by: i &+ 1), 0x60, e &- i &- 1) {
                let j = Int(bitPattern: p) &- Int(bitPattern: b); if j > i &+ 1 { mEnd = j &+ 1 }
            } else if x == 0x3C, let p = memchr(b.advanced(by: i &+ 1), 0x3E, e &- i &- 1) {
                let j = Int(bitPattern: p) &- Int(bitPattern: b); if j > i &+ 1 { mEnd = j &+ 1 }
            } else if x == 0x5B || (x == 0x21 && i &+ 1 < e && b[i &+ 1] == 0x5B) {
                let ob = x == 0x21 ? i &+ 1 : i
                if ob &+ 1 < e, let p = memchr(b.advanced(by: ob &+ 1), 0x5D, e &- ob &- 1) {
                    let j = Int(bitPattern: p) &- Int(bitPattern: b)
                    if (x == 0x21 || j > ob &+ 1) && j &+ 2 < e && b[j &+ 1] == 0x28,
                       let q = memchr(b.advanced(by: j &+ 2), 0x29, e &- j &- 2) {
                        let k = Int(bitPattern: q) &- Int(bitPattern: b); if k > j &+ 2 { mEnd = k &+ 1 }
                    }
                }
            }
            if mEnd > i {
                if !hasMatch { hasMatch = true; scratch.removeAll(keepingCapacity: true); phs.reserveCapacity(4) }
                if i > last { scratch.append(contentsOf: UnsafeBufferPointer(start: b.advanced(by: last), count: i &- last)) }
                let ph = phIdx < Self.phTags.count ? Self.phTags[phIdx] : "<ph id=\"\(phIdx)\"/>"
                scratch.append(contentsOf: phIdx < Self.phBytes.count ? Self.phBytes[phIdx] : Array(ph.utf8))
                phs[ph] = fastUTF8(b, i, mEnd); phIdx &+= 1; last = mEnd; i = mEnd
            } else { i &+= 1 }
        }
        if hasMatch {
            if last < e { scratch.append(contentsOf: UnsafeBufferPointer(start: b.advanced(by: last), count: e &- last)) }
            chunks.append(.text(scratch.withUnsafeBufferPointer { fastUTF8($0.baseAddress!, 0, $0.count) }, phs))
        } else {
            chunks.append(.text(fastUTF8(b, s, e), [:]))
        }
    }
}
