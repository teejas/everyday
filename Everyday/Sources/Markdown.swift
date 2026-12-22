import AppKit

final class Paper: NSTextView {
    var raw = false
    var formatting = false
    var active = -1
    var pendingEdit: NSRange?
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if let replacement = replacementString, affectedCharRange.location != NSNotFound {
            pendingEdit = NSRange(location: affectedCharRange.location, length: (replacement as NSString).length)
        } else { pendingEdit = nil }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }
    static let body = NSFont.systemFont(ofSize: 18)
    static let rules: [(String, NSRegularExpression)] = [
        ("heading", #"^(#{1,6} +)(.+)$"#),
        ("quote", #"^(> +)(.+)$"#),
        ("bold", #"(\*\*)(.+?)(\*\*)"#),
        ("italic", #"(?<!\*)(\*)([^*\n]+)(\*)(?!\*)"#),
        ("code", #"(`)([^`]+)(`)"#),
        ("strike", #"(~~)(.+?)(~~)"#),
        ("link", #"(\[)([^\]]+)(\]\([^)]+\))"#),
        ("task", #"^\s*[-*] (\[[ xX]\])"#)
    ].map { ($0.0, try! NSRegularExpression(pattern: $0.1)) }

    func render(force: Bool = false, edit: NSRange? = nil) {
        guard !formatting, !hasMarkedText(), let store = textStorage else { return }
        let text = store.string as NSString
        let cursor = min(selectedRange().location, text.length)
        let line = text.lineRange(for: NSRange(location: cursor, length: 0))
        if !force && edit == nil && line.location == active { return }
        formatting = true
        defer { formatting = false }
        let previous = active
        active = line.location
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        style.paragraphSpacing = 5
        let base: [NSAttributedString.Key: Any] = [.font: Self.body, .foregroundColor: NSColor.textColor, .paragraphStyle: style]
        let all = NSRange(location: 0, length: text.length)
        var area: NSRange
        if force || previous < 0 || previous > text.length { area = all }
        else { area = NSUnionRange(line, text.lineRange(for: NSRange(location: previous, length: 0))) }
        if let change = edit, NSMaxRange(change) <= text.length {
            area = NSUnionRange(area, text.lineRange(for: change))
        }
        store.beginEditing()
        store.setAttributes(base, range: area)
        if !raw {
            var start = area.location
            while start < NSMaxRange(area) {
                let r = text.lineRange(for: NSRange(location: start, length: 0))
                let part = text.substring(with: r)
                let editing = r.location == line.location
                for (kind, regex) in Self.rules {
                    for m in regex.matches(in: part, range: NSRange(location: 0, length: (part as NSString).length)) {
                        func group(_ n: Int) -> NSRange {
                            let g = m.range(at: n)
                            return NSRange(location: start + g.location, length: g.length)
                        }
                        if kind == "task" {
                            let checked = text.substring(with: group(1)) != "[ ]"
                            store.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: group(1))
                            if checked { store.addAttribute(.strikethroughStyle, value: 1, range: r) }
                            continue
                        }
                        var a: [NSAttributedString.Key: Any] = [:]
                        switch kind {
                        case "heading": a[.font] = NSFont.systemFont(ofSize: max(19, 36 - CGFloat(group(1).length) * 3), weight: .bold)
                        case "bold": a[.font] = NSFont.boldSystemFont(ofSize: 18)
                        case "italic": a[.font] = NSFontManager.shared.convert(Self.body, toHaveTrait: .italicFontMask)
                        case "code":
                            a[.font] = NSFont.monospacedSystemFont(ofSize: 16, weight: .regular)
                            a[.backgroundColor] = NSColor.quaternaryLabelColor
                        case "quote": a[.foregroundColor] = NSColor.secondaryLabelColor
                        case "strike": a[.strikethroughStyle] = 1
                        default: a[.foregroundColor] = NSColor.linkColor
                        }
                        store.addAttributes(a, range: group(2))
                        for n in [1,3] where n < m.numberOfRanges {
                            if editing { store.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: group(n)) }
                            else { store.addAttributes([.foregroundColor: NSColor.clear, .font: NSFont.systemFont(ofSize: 0.1)], range: group(n)) }
                        }
                    }
                }
                start = NSMaxRange(r)
            }
        }
        store.endEditing()
        typingAttributes = base
    }

    override func mouseDown(with event: NSEvent) {
        let i = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        let t = string as NSString
        if !raw && i < t.length, let task = Self.rules.last?.1 {
            let r = t.lineRange(for: NSRange(location: i, length: 0))
            if let match = task.firstMatch(in: t.substring(with: r), range: NSRange(location: 0, length: r.length)) {
                let box = NSRange(location: r.location + match.range(at: 1).location, length: 3)
                if NSLocationInRange(i, box) {
                    insertText(t.substring(with: box) == "[ ]" ? "[x]" : "[ ]", replacementRange: box)
                    return
                }
            }
        }
        super.mouseDown(with: event)
    }
}
