import Foundation
import os

private final class FastUUIDGenerator: @unchecked Sendable {
    private var lock = os_unfair_lock()
    private var counter: UInt64 = 0
    private let seed = UInt64.random(in: 0...UInt64.max)
    @inline(__always) func next() -> UUID {
        os_unfair_lock_lock(&lock); counter &+= 1; let c = counter; os_unfair_lock_unlock(&lock)
        var s = seed, v = c
        return withUnsafeBytes(of: &s) { sb in withUnsafeBytes(of: &v) { vb in
            UUID(uuid: (sb[0], sb[1], sb[2], sb[3], sb[4], sb[5], (sb[6] & 0x0F) | 0x40, sb[7],
                        (vb[0] & 0x3F) | 0x80, vb[1], vb[2], vb[3], vb[4], vb[5], vb[6], vb[7]))
        } }
    }
}
private let sharedUUIDGen = FastUUIDGenerator()

public struct SubtitleParagraph: Identifiable {
    public let id: UUID
    public var index: Int
    public var startTime: String, endTime: String, text: String
    public var metadata: String?
    public init(index: Int, startTime: String, endTime: String, text: String, metadata: String? = nil) {
        self.id = sharedUUIDGen.next(); self.index = index; self.startTime = startTime
        self.endTime = endTime; self.text = text; self.metadata = metadata
    }
}

public protocol SubtitleParser {
    func parse(content: String) -> [SubtitleParagraph]
    func write(paragraphs: [SubtitleParagraph]) -> String
}

@inline(__always) private func fastSlice(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int) -> String {
    let len = e &- s
    guard len > 0 else { return "" }
    return String(unsafeUninitializedCapacity: len) { memcpy($0.baseAddress!, b.advanced(by: s), len); return len }
}
@inline(__always) private func isDigit(_ x: UInt8) -> Bool { x >= 0x30 && x <= 0x39 }
@inline(__always) private func trimASCII(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int) -> (Int, Int) {
    var a = s, z = e
    while a < z && (b[a] == 0x20 || b[a] == 0x09 || b[a] == 0x0D) { a &+= 1 }
    while z > a && (b[z &- 1] == 0x20 || b[z &- 1] == 0x09 || b[z &- 1] == 0x0D) { z &-= 1 }
    return (a, z)
}
@inline(__always) private func hasPrefixASCII(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int, _ prefix: StaticString) -> Bool {
    let plen = prefix.utf8CodeUnitCount
    guard e &- s >= plen else { return false }
    return prefix.withUTF8Buffer { p in for k in 0..<plen where b[s &+ k] != p[k] { return false }; return true }
}
@inline(__always) private func parseIntASCII(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int) -> Int? {
    guard s < e else { return nil }
    var val = 0, i = s
    while i < e {
        let x = b[i]; guard isDigit(x) else { return nil }
        let (m, ov1) = val.multipliedReportingOverflow(by: 10), (a, ov2) = m.addingReportingOverflow(Int(x &- 0x30))
        if ov1 || ov2 { return nil }; val = a; i &+= 1
    }
    return val
}
@inline(__always) private func scanTimecode(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int, optHours: Bool) -> Int? {
    var i = s, d1 = 0
    while i < e && isDigit(b[i]) { d1 &+= 1; i &+= 1 }
    guard d1 >= 1 && i &+ 3 <= e && b[i] == 0x3A && isDigit(b[i &+ 1]) && isDigit(b[i &+ 2]) else { return nil }
    i &+= 3
    if i < e && b[i] == 0x3A {
        guard (d1 <= 2 || optHours) && i &+ 3 <= e && isDigit(b[i &+ 1]) && isDigit(b[i &+ 2]) else { return nil }
        i &+= 3
    } else if !optHours { return nil }
    guard i &+ 4 <= e && (b[i] == 0x2C || b[i] == 0x2E) && isDigit(b[i &+ 1]) && isDigit(b[i &+ 2]) && isDigit(b[i &+ 3]) else { return nil }
    return i &+ 4
}
@inline(__always) private func parseTimecodeLine(_ b: UnsafePointer<UInt8>, _ s: Int, _ e: Int, optHours: Bool) -> (String, String, String?)? {
    var i = s
    while i < e && (b[i] == 0x20 || b[i] == 0x09) { i &+= 1 }
    let ss = i; guard let se = scanTimecode(b, ss, e, optHours: optHours) else { return nil }
    i = se; while i < e && (b[i] == 0x20 || b[i] == 0x09) { i &+= 1 }
    let a0 = i; while i < e && (b[i] == 0x2D || b[i] == 0x3D) { i &+= 1 }
    guard i > a0 && i < e && b[i] == 0x3E else { return nil }
    while i < e && b[i] == 0x3E { i &+= 1 }
    while i < e && (b[i] == 0x20 || b[i] == 0x09) { i &+= 1 }
    let es = i; guard let ee = scanTimecode(b, es, e, optHours: optHours) else { return nil }
    let (ms, me) = trimASCII(b, ee, e)
    return (fastSlice(b, ss, se), fastSlice(b, es, ee), ms < me ? fastSlice(b, ms, me) : nil)
}
@inline(__always) private func trimmedBuf(_ buf: [UInt8]) -> String? {
    var a = 0, z = buf.count
    while a < z && (buf[a] == 0x20 || buf[a] == 0x09 || buf[a] == 0x0A || buf[a] == 0x0D) { a &+= 1 }
    while z > a && (buf[z &- 1] == 0x20 || buf[z &- 1] == 0x09 || buf[z &- 1] == 0x0A || buf[z &- 1] == 0x0D) { z &-= 1 }
    return a < z ? buf.withUnsafeBufferPointer { fastSlice($0.baseAddress!, a, z) } : nil
}

private func parseCueLines(content: String, isVTT: Bool) -> [SubtitleParagraph] {
    var str = content
    return str.withUTF8 { buf in
        let n = buf.count; guard let b = buf.baseAddress else { return [] }
        var out: [SubtitleParagraph] = []; out.reserveCapacity(max(8, n >> 6))
        var curIdx = 0, curTimes: (String, String, String?)?, textBuf: [UInt8] = []
        textBuf.reserveCapacity(128)
        var headerFound = !isVTT, inNote = false, lineIdx = 0

        func flush() {
            if let t = curTimes, !textBuf.isEmpty, let txt = trimmedBuf(textBuf) {
                out.append(SubtitleParagraph(index: isVTT ? out.count &+ 1 : curIdx, startTime: t.0, endTime: t.1, text: txt, metadata: t.2))
            }
            textBuf.removeAll(keepingCapacity: true); curTimes = nil
        }

        var pos = (isVTT && n >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) ? 3 : 0
        while pos < n {
            let nl = memchr(b.advanced(by: pos), 0x0A, n &- pos)
            let end = nl != nil ? (Int(bitPattern: nl!) &- Int(bitPattern: b)) : n
            let lineEnd = (end > pos && b[end &- 1] == 0x0D) ? end &- 1 : end
            let (ts, te) = trimASCII(b, pos, lineEnd)
            defer { pos = end &+ 1; lineIdx &+= 1 }

            if isVTT {
                if lineIdx == 0 && hasPrefixASCII(b, ts, te, "WEBVTT") { headerFound = true; continue }
                if !headerFound { continue }
                if ts == te { if inNote { inNote = false } else if !textBuf.isEmpty { flush() }; continue }
                if hasPrefixASCII(b, ts, te, "NOTE") { inNote = true; continue }
                if inNote { continue }
            }
            if let parsed = parseTimecodeLine(b, ts, te, optHours: isVTT) {
                if !textBuf.isEmpty || isVTT { flush() }
                curTimes = parsed
            } else if ts == te {
                if !textBuf.isEmpty { flush() }
            } else if curTimes == nil {
                if !isVTT, let idx = parseIntASCII(b, ts, te) { curIdx = idx }
            } else {
                if !textBuf.isEmpty { textBuf.append(0x0A) }
                textBuf.append(contentsOf: UnsafeBufferPointer(start: b.advanced(by: pos), count: lineEnd &- pos))
            }
        }
        flush()
        return out
    }
}

public class SRTParser: SubtitleParser {
    public init() {}
    public func parse(content: String) -> [SubtitleParagraph] { parseCueLines(content: content, isVTT: false) }
    public func write(paragraphs: [SubtitleParagraph]) -> String {
        var out = ""; out.reserveCapacity(paragraphs.count * 64)
        for (i, p) in paragraphs.enumerated() {
            out += "\(p.index != 0 ? p.index : i + 1)\n\(p.startTime) --> \(p.endTime)"
            if let m = p.metadata { out += " \(m)" }
            out += "\n\(p.text)\n\n"
        }
        return out
    }
}

public class VTTParser: SubtitleParser {
    public init() {}
    public func parse(content: String) -> [SubtitleParagraph] { parseCueLines(content: content, isVTT: true) }
    public func write(paragraphs: [SubtitleParagraph]) -> String {
        var out = "WEBVTT\n\n"; out.reserveCapacity(paragraphs.count * 64 + 8)
        for p in paragraphs {
            out += "\(p.startTime) --> \(p.endTime)"
            if let m = p.metadata { out += " \(m)" }
            out += "\n\(p.text)\n\n"
        }
        return out
    }
}

public class ASSParser: SubtitleParser {
    public var header = ""
    public var formatFields: [String] = []
    public init() {}

    public func parse(content: String) -> [SubtitleParagraph] {
        var str = content
        return str.withUTF8 { buf in
            let n = buf.count; guard let b = buf.baseAddress else { return [] }
            var out: [SubtitleParagraph] = []; out.reserveCapacity(max(8, n >> 6))
            var eventsStarted = false, headerBytes: [UInt8] = [], fieldKind: [UInt8] = [], fieldKeyBytes: [[UInt8]] = [], metaBuf: [UInt8] = []
            headerBytes.reserveCapacity(min(n, 4096)); metaBuf.reserveCapacity(128)
            let commentPrefix = Array("type=comment;".utf8)

            var pos = 0
            while pos < n {
                let nl = memchr(b.advanced(by: pos), 0x0A, n &- pos)
                let end = nl != nil ? (Int(bitPattern: nl!) &- Int(bitPattern: b)) : n
                let lineEnd = (end > pos && b[end &- 1] == 0x0D) ? end &- 1 : end
                let (ts, te) = trimASCII(b, pos, lineEnd)
                defer { pos = end &+ 1 }

                if !eventsStarted {
                    if !headerBytes.isEmpty { headerBytes.append(0x0A) }
                    headerBytes.append(contentsOf: UnsafeBufferPointer(start: b.advanced(by: pos), count: lineEnd &- pos))
                    if hasPrefixASCII(b, ts, te, "[Events]") { eventsStarted = true }
                    continue
                }
                if hasPrefixASCII(b, ts, te, "Format:") {
                    if !headerBytes.isEmpty { headerBytes.append(0x0A) }
                    headerBytes.append(contentsOf: UnsafeBufferPointer(start: b.advanced(by: pos), count: lineEnd &- pos))
                    let (fs, fe) = trimASCII(b, ts &+ 7, te)
                    formatFields.removeAll(keepingCapacity: true); fieldKind.removeAll(keepingCapacity: true); fieldKeyBytes.removeAll(keepingCapacity: true)
                    var cs = fs, i = fs
                    while i <= fe {
                        if i == fe || b[i] == 0x2C {
                            let (a, z) = trimASCII(b, cs, i); let f = fastSlice(b, a, z); formatFields.append(f)
                            let fl = f.lowercased(); fieldKind.append(fl == "start" ? 1 : (fl == "end" ? 2 : (fl == "text" ? 3 : 0)))
                            var kb = Array(f.utf8); kb.append(0x3D); fieldKeyBytes.append(kb); cs = i &+ 1
                        }
                        i &+= 1
                    }
                    continue
                }
                let isD = hasPrefixASCII(b, ts, te, "Dialogue:"), isC = !isD && hasPrefixASCII(b, ts, te, "Comment:")
                guard (isD || isC) && !formatFields.isEmpty else { continue }
                let (ds, de) = trimASCII(b, ts &+ (isC ? 8 : 9), te), fc = formatFields.count
                var st = "", et = "", txt = ""; metaBuf.removeAll(keepingCapacity: true)
                if isC { metaBuf.append(contentsOf: commentPrefix) }
                var fi = 0, ps = ds
                while fi < fc {
                    let pe: Int, ns: Int
                    if fi == fc &- 1 { pe = de; ns = de }
                    else if let cp = memchr(b.advanced(by: ps), 0x2C, de &- ps) { pe = Int(bitPattern: cp) &- Int(bitPattern: b); ns = pe &+ 1 }
                    else { fi = -1; break }
                    switch fieldKind[fi] {
                    case 1: st = fastSlice(b, ps, pe)
                    case 2: et = fastSlice(b, ps, pe)
                    case 3: txt = fastSlice(b, ps, pe)
                    default:
                        if !metaBuf.isEmpty && metaBuf.last != 0x3B { metaBuf.append(0x3B) }
                        metaBuf.append(contentsOf: fieldKeyBytes[fi])
                        metaBuf.append(contentsOf: UnsafeBufferPointer(start: b.advanced(by: ps), count: pe &- ps))
                    }
                    ps = ns; fi &+= 1
                }
                if fi == fc {
                    let ms = metaBuf.isEmpty ? "" : metaBuf.withUnsafeBufferPointer { fastSlice($0.baseAddress!, 0, $0.count) }
                    out.append(SubtitleParagraph(index: out.count &+ 1, startTime: st, endTime: et, text: txt, metadata: ms))
                }
            }
            header = headerBytes.isEmpty ? "" : headerBytes.withUnsafeBufferPointer { fastSlice($0.baseAddress!, 0, $0.count) }
            return out
        }
    }

    public func write(paragraphs: [SubtitleParagraph]) -> String {
        var out = header + "\n"; out.reserveCapacity(header.utf8.count + paragraphs.count * 80 + 16)
        let lowers = formatFields.map { $0.lowercased() }
        for p in paragraphs {
            var isC = false, meta: [Substring: Substring] = [:]
            if let m = p.metadata {
                for c in m.split(separator: ";") {
                    if let eq = c.firstIndex(of: "=") {
                        let k = c[..<eq], v = c[c.index(after: eq)...]
                        if k == "type" && v == "comment" { isC = true } else { meta[k] = v }
                    }
                }
            }
            out += isC ? "Comment: " : "Dialogue: "
            for (idx, field) in formatFields.enumerated() {
                if idx > 0 { out += "," }
                switch lowers[idx] {
                case "start": out += p.startTime
                case "end": out += p.endTime
                case "text": out += p.text
                default: out += meta[field[...]].map(String.init) ?? "0"
                }
            }
            out += "\n"
        }
        return out
    }
}
