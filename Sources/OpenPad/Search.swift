import Foundation

struct SearchEntry {
    let key: String
    let fulls: [String]
    let initials: [String]
    let words: [String]
    let nameLength: Int
}

enum SearchEngine {
    static func norm(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    static func latinRaw(_ s: String) -> String {
        let m = NSMutableString(string: s)
        CFStringTransform(m, nil, kCFStringTransformToLatin, false)
        CFStringTransform(m, nil, kCFStringTransformStripCombiningMarks, false)
        return m as String
    }

    static func latin(_ s: String) -> String { norm(latinRaw(s)) }

    static func splitWords(_ s: String) -> [String] {
        var words: [String] = []
        var cur = ""
        var prev: Character?
        for ch in s {
            if !(ch.isLetter || ch.isNumber) {
                if !cur.isEmpty { words.append(cur); cur = "" }
                prev = nil
                continue
            }
            if let p = prev,
               (p.isLowercase && ch.isUppercase) || (p.isLetter && ch.isNumber) || (p.isNumber && ch.isLetter) {
                if !cur.isEmpty { words.append(cur); cur = "" }
            }
            cur.append(ch)
            prev = ch
        }
        if !cur.isEmpty { words.append(cur) }
        return words
    }

    static func entry(key: String, names: [String]) -> SearchEntry {
        var fulls = Set<String>(), initials = Set<String>(), words = Set<String>()
        for n in names where !n.isEmpty {
            for variant in Set([n, latinRaw(n)]) {
                let ws = splitWords(variant)
                fulls.insert(norm(variant))
                fulls.insert(norm(ws.joined()))
                for w in ws { words.insert(norm(w)) }
                if ws.count > 1 { initials.insert(norm(String(ws.compactMap { $0.first }))) }
            }
        }
        return SearchEntry(key: key,
                           fulls: Array(fulls),
                           initials: Array(initials),
                           words: Array(words),
                           nameLength: names.first?.count ?? 0)
    }

    static func isSubsequence(_ q: String, of s: String) -> Bool {
        var it = s.makeIterator()
        for c in q {
            var found = false
            while let x = it.next() { if x == c { found = true; break } }
            if !found { return false }
        }
        return true
    }

    static func score(_ e: SearchEntry, queries: [String]) -> Int? {
        var best = 0
        for q in queries where !q.isEmpty {
            let qc = q.replacingOccurrences(of: " ", with: "")
            for f in e.fulls {
                if f == q || f == qc { best = max(best, 1000) }
                else if f.hasPrefix(q) || f.hasPrefix(qc) { best = max(best, 900) }
                else if f.contains(q) || f.contains(qc) { best = max(best, 500) }
            }
            if qc.count >= 2 {
                for i in e.initials {
                    if i == qc { best = max(best, 850) }
                    else if i.hasPrefix(qc) { best = max(best, 800) }
                }
            }
            for w in e.words where w.hasPrefix(qc) { best = max(best, 700) }
            if best == 0 && qc.count >= 2 {
                for f in e.fulls where isSubsequence(qc, of: f) { best = max(best, 150) }
            }
        }
        return best > 0 ? best : nil
    }
}
