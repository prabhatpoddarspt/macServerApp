import SwiftUI
import AppKit

// MARK: - Language & Comment Syntax Detection

enum CommentSyntax: Equatable {
    case line(String)
    case block(open: String, close: String)
}

enum CodeLanguage: String, CaseIterable, Equatable {
    case env
    case json
    case javascript
    case typescript
    case shell
    case nginx
    case yaml
    case toml
    case ini
    case python
    case swift
    case go
    case rust
    case css
    case html
    case markdown
    case sql
    case docker
    case plainText

    var displayName: String {
        switch self {
        case .env: return ".env"
        case .json: return "JSON"
        case .javascript: return "JavaScript"
        case .typescript: return "TypeScript"
        case .shell: return "Shell"
        case .nginx: return "Nginx"
        case .yaml: return "YAML"
        case .toml: return "TOML"
        case .ini: return "Config / INI"
        case .python: return "Python"
        case .swift: return "Swift"
        case .go: return "Go"
        case .rust: return "Rust"
        case .css: return "CSS"
        case .html: return "HTML / XML"
        case .markdown: return "Markdown"
        case .sql: return "SQL"
        case .docker: return "Dockerfile"
        case .plainText: return "Plain Text"
        }
    }

    var commentSyntax: CommentSyntax {
        switch self {
        case .env, .shell, .nginx, .yaml, .toml, .ini, .python, .docker, .plainText:
            return .line("#")
        case .json, .javascript, .typescript, .swift, .go, .rust:
            return .line("//")
        case .sql:
            return .line("--")
        case .css:
            return .block(open: "/*", close: "*/")
        case .html, .markdown:
            return .block(open: "<!--", close: "-->")
        }
    }

    var tabWidth: Int {
        switch self {
        case .python, .swift, .go, .rust:
            return 4
        default:
            return 2
        }
    }

    static func detect(filename: String?, path: String? = nil) -> CodeLanguage {
        let rawName = (filename?.isEmpty == false ? filename! : (path.map { ($0 as NSString).lastPathComponent } ?? ""))
        let lower = rawName.lowercased()
        let lowerPath = (path ?? "").lowercased()

        // .env and variants (.env, .env.local, .env.production, .env.example, prod.env)
        if lower == ".env" || lower.hasPrefix(".env.") || lower.hasSuffix(".env") || lower == "env.example" || lower == "env.sample" {
            return .env
        }

        // Nginx configs (check before generic .conf)
        if lower.contains("nginx") || lowerPath.contains("/nginx/") || lower.hasSuffix(".nginx") {
            return .nginx
        }

        // Dockerfiles & common dotfiles
        if lower == "dockerfile" || lower.hasPrefix("dockerfile.") || lower.hasSuffix(".dockerfile") {
            return .docker
        }

        let ext = (lower as NSString).pathExtension
        switch ext {
        case "json", "jsonc", "geojson", "webmanifest":
            return .json
        case "js", "jsx", "mjs", "cjs":
            return .javascript
        case "ts", "tsx", "mts", "cts":
            return .typescript
        case "sh", "bash", "zsh", "fish":
            return .shell
        case "yml", "yaml":
            return .yaml
        case "toml":
            return .toml
        case "ini", "cfg", "conf", "properties", "service", "timer", "socket", "envrc":
            return .ini
        case "py", "pyw":
            return .python
        case "swift":
            return .swift
        case "go":
            return .go
        case "rs":
            return .rust
        case "css", "scss", "less":
            return .css
        case "html", "htm", "xml", "svg", "plist", "xhtml":
            return .html
        case "md", "markdown", "mdx":
            return .markdown
        case "sql":
            return .sql
        default:
            break
        }

        // Extensionless dotfiles and config filenames
        switch lower {
        case ".eslintrc", ".prettierrc", ".babelrc", "tsconfig.json", "package.json":
            return .json
        case ".bashrc", ".zshrc", ".profile", ".bash_profile", ".zprofile", ".bash_aliases", ".envrc":
            return .shell
        case ".gitignore", ".dockerignore", ".npmignore", ".editorconfig", "hosts", "crontab", "procfile", "makefile":
            return .ini
        case "go.mod", "go.sum":
            return .go
        case "cargo.lock":
            return .toml
        default:
            return .plainText
        }
    }
}

// MARK: - VS Code Comment Toggle Logic

enum CodeCommenter {
    struct EditResult {
        let replacementRange: NSRange
        let replacementText: String
        let newSelectedRange: NSRange
    }

    static func toggleComment(in text: String, selectedRange: NSRange, syntax: CommentSyntax) -> EditResult? {
        let nsText = text as NSString
        let totalLength = nsText.length
        let clampedLoc = min(max(0, selectedRange.location), totalLength)
        let clampedEnd = min(max(clampedLoc, selectedRange.location + selectedRange.length), totalLength)

        // If selection is non-empty and ends right at column 0 of a new line, exclude that trailing line (VS Code behavior)
        var lineQueryRange = NSRange(location: clampedLoc, length: clampedEnd - clampedLoc)
        if lineQueryRange.length > 0 {
            let lastChar = nsText.character(at: clampedEnd - 1)
            if lastChar == 0x0A || lastChar == 0x0D {
                lineQueryRange.length -= 1
            }
        }

        let fullLineRange = nsText.lineRange(for: lineQueryRange)
        let blockWithNewline = nsText.substring(with: fullLineRange)

        // Preserve trailing line ending if present
        var trailingNewline = ""
        var blockBody = blockWithNewline
        if blockBody.hasSuffix("\r\n") {
            trailingNewline = "\r\n"
            blockBody.removeLast(2)
        } else if blockBody.hasSuffix("\n") {
            trailingNewline = "\n"
            blockBody.removeLast(1)
        } else if blockBody.hasSuffix("\r") {
            trailingNewline = "\r"
            blockBody.removeLast(1)
        }

        switch syntax {
        case .line(let token):
            return toggleLineComments(
                blockBody: blockBody,
                trailingNewline: trailingNewline,
                fullLineRange: fullLineRange,
                originalSelection: NSRange(location: clampedLoc, length: clampedEnd - clampedLoc),
                token: token
            )
        case .block(let open, let close):
            return toggleBlockComment(
                blockBody: blockBody,
                trailingNewline: trailingNewline,
                fullLineRange: fullLineRange,
                originalSelection: NSRange(location: clampedLoc, length: clampedEnd - clampedLoc),
                open: open,
                close: close
            )
        }
    }

    private static func splitLinesPreservingEndings(_ text: String) -> [(content: String, ending: String)] {
        var result: [(String, String)] = []
        var current = ""
        let scalars = Array(text.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let s = scalars[i]
            if s == "\r" {
                if i + 1 < scalars.count && scalars[i + 1] == "\n" {
                    result.append((current, "\r\n"))
                    current = ""
                    i += 2
                    continue
                } else {
                    result.append((current, "\r"))
                    current = ""
                    i += 1
                    continue
                }
            } else if s == "\n" {
                result.append((current, "\n"))
                current = ""
                i += 1
                continue
            }
            current.unicodeScalars.append(s)
            i += 1
        }
        result.append((current, ""))
        return result
    }

    private static func leadingWhitespaceUTF16Count(_ line: String) -> Int {
        var count = 0
        for unit in line.utf16 {
            if unit == 0x20 || unit == 0x09 {
                count += 1
            } else {
                break
            }
        }
        return count
    }

    private static func isWhitespaceOnly(_ line: String) -> Bool {
        line.utf16.allSatisfy { $0 == 0x20 || $0 == 0x09 }
    }

    private static func toggleLineComments(
        blockBody: String,
        trailingNewline: String,
        fullLineRange: NSRange,
        originalSelection: NSRange,
        token: String
    ) -> EditResult {
        var lines = splitLinesPreservingEndings(blockBody)
        let tokenWithSpace = token + " "
        let nonEmptyIndices = lines.indices.filter { !isWhitespaceOnly(lines[$0].content) }

        // If every line is blank, toggle comment on all of them
        let targetIndices = nonEmptyIndices.isEmpty ? Array(lines.indices) : nonEmptyIndices

        let allCommented = targetIndices.allSatisfy { idx in
            let line = lines[idx].content
            let indent = leadingWhitespaceUTF16Count(line)
            return (line as NSString).substring(from: indent).hasPrefix(token)
        }

        var lineDeltas = Array(repeating: 0, count: lines.count)
        var lineEditOffsets = Array(repeating: 0, count: lines.count)

        if allCommented {
            for idx in targetIndices {
                let line = lines[idx].content
                let indent = leadingWhitespaceUTF16Count(line)
                let nsLine = line as NSString
                let afterIndent = nsLine.substring(from: indent)
                if afterIndent.hasPrefix(tokenWithSpace) {
                    let prefix = nsLine.substring(to: indent)
                    let rest = (afterIndent as NSString).substring(from: (tokenWithSpace as NSString).length)
                    lines[idx].content = prefix + rest
                    lineDeltas[idx] = -(tokenWithSpace as NSString).length
                    lineEditOffsets[idx] = indent
                } else if afterIndent.hasPrefix(token) {
                    let prefix = nsLine.substring(to: indent)
                    let rest = (afterIndent as NSString).substring(from: (token as NSString).length)
                    lines[idx].content = prefix + rest
                    lineDeltas[idx] = -(token as NSString).length
                    lineEditOffsets[idx] = indent
                }
            }
        } else {
            let minIndent: Int
            if nonEmptyIndices.isEmpty {
                minIndent = 0
            } else {
                minIndent = nonEmptyIndices.map { leadingWhitespaceUTF16Count(lines[$0].content) }.min() ?? 0
            }

            for idx in targetIndices {
                let line = lines[idx].content
                let nsLine = line as NSString
                let insertPos = min(minIndent, nsLine.length)
                let prefix = nsLine.substring(to: insertPos)
                let rest = nsLine.substring(from: insertPos)
                lines[idx].content = prefix + tokenWithSpace + rest
                lineDeltas[idx] = (tokenWithSpace as NSString).length
                lineEditOffsets[idx] = insertPos
            }
        }

        let newBody = lines.map { $0.content + $0.ending }.joined()
        let replacementText = newBody + trailingNewline

        // Compute new selection cleanly
        let newSelection: NSRange
        if originalSelection.length == 0 {
            let relCaret = originalSelection.location - fullLineRange.location
            let delta = lineDeltas.first ?? 0
            let editOffset = lineEditOffsets.first ?? 0
            let updatedCaret: Int
            if delta >= 0 {
                updatedCaret = relCaret >= editOffset ? relCaret + delta : relCaret
            } else {
                if relCaret <= editOffset {
                    updatedCaret = relCaret
                } else {
                    updatedCaret = max(editOffset, relCaret + delta)
                }
            }
            let maxBodyLen = (newBody as NSString).length
            newSelection = NSRange(
                location: fullLineRange.location + min(max(0, updatedCaret), maxBodyLen),
                length: 0
            )
        } else {
            let newBodyLen = (newBody as NSString).length
            newSelection = NSRange(location: fullLineRange.location, length: newBodyLen)
        }

        return EditResult(
            replacementRange: fullLineRange,
            replacementText: replacementText,
            newSelectedRange: newSelection
        )
    }

    private static func toggleBlockComment(
        blockBody: String,
        trailingNewline: String,
        fullLineRange: NSRange,
        originalSelection: NSRange,
        open: String,
        close: String
    ) -> EditResult {
        let indentCount = leadingWhitespaceUTF16Count(blockBody)
        let nsBody = blockBody as NSString
        let indentPrefix = nsBody.substring(to: min(indentCount, nsBody.length))
        let rest = nsBody.substring(from: min(indentCount, nsBody.length))
        let trimmedRight = rest.replacingOccurrences(of: "[ \\t]+$", with: "", options: .regularExpression)

        let newBody: String
        if trimmedRight.hasPrefix(open) && trimmedRight.hasSuffix(close) && trimmedRight.count >= open.count + close.count {
            var inner = String(trimmedRight.dropFirst(open.count).dropLast(close.count))
            if inner.hasPrefix(" ") { inner.removeFirst() }
            if inner.hasSuffix(" ") { inner.removeLast() }
            newBody = indentPrefix + inner
        } else {
            newBody = "\(indentPrefix)\(open) \(trimmedRight) \(close)"
        }

        let replacementText = newBody + trailingNewline
        let newSelection: NSRange
        if originalSelection.length == 0 {
            let delta = (newBody as NSString).length - nsBody.length
            let rel = max(0, originalSelection.location - fullLineRange.location + delta)
            newSelection = NSRange(
                location: fullLineRange.location + min(rel, (newBody as NSString).length),
                length: 0
            )
        } else {
            newSelection = NSRange(location: fullLineRange.location, length: (newBody as NSString).length)
        }

        return EditResult(
            replacementRange: fullLineRange,
            replacementText: replacementText,
            newSelectedRange: newSelection
        )
    }
}

// MARK: - Syntax Highlighter (Fast Single-Pass UTF-16 Scanner)

enum EditorPalette {
    static let background = NSColor(red: 24 / 255, green: 24 / 255, blue: 27 / 255, alpha: 1)
    static let gutterBackground = NSColor(red: 18 / 255, green: 18 / 255, blue: 21 / 255, alpha: 1)
    static let gutterBorder = NSColor(white: 1, alpha: 0.06)
    static let gutterText = NSColor(red: 113 / 255, green: 113 / 255, blue: 122 / 255, alpha: 0.7)
    static let gutterActiveText = NSColor(red: 212 / 255, green: 212 / 255, blue: 216 / 255, alpha: 1)
    static let currentLineHighlight = NSColor.white.withAlphaComponent(0.035)
    static let insertionPoint = NSColor(red: 6 / 255, green: 182 / 255, blue: 212 / 255, alpha: 1)
    static let selection = NSColor(red: 6 / 255, green: 182 / 255, blue: 212 / 255, alpha: 0.24)

    // VS Code Dark+ inspired token colors
    static let plain = NSColor(red: 228 / 255, green: 228 / 255, blue: 231 / 255, alpha: 1)
    static let comment = NSColor(red: 106 / 255, green: 153 / 255, blue: 85 / 255, alpha: 1)
    static let key = NSColor(red: 156 / 255, green: 220 / 255, blue: 254 / 255, alpha: 1)
    static let keyword = NSColor(red: 86 / 255, green: 156 / 255, blue: 214 / 255, alpha: 1)
    static let controlKeyword = NSColor(red: 197 / 255, green: 134 / 255, blue: 192 / 255, alpha: 1)
    static let string = NSColor(red: 206 / 255, green: 145 / 255, blue: 120 / 255, alpha: 1)
    static let number = NSColor(red: 181 / 255, green: 206 / 255, blue: 168 / 255, alpha: 1)
    static let type = NSColor(red: 78 / 255, green: 201 / 255, blue: 176 / 255, alpha: 1)
    static let variable = NSColor(red: 79 / 255, green: 193 / 255, blue: 255 / 255, alpha: 1)
    static let punctuation = NSColor(red: 161 / 255, green: 161 / 255, blue: 170 / 255, alpha: 1)
}

enum CodeSyntaxHighlighter {
    enum TokenKind {
        case comment
        case key
        case keyword
        case controlKeyword
        case string
        case number
        case type
        case variable
        case punctuation
        case heading

        var color: NSColor {
            switch self {
            case .comment: return EditorPalette.comment
            case .key: return EditorPalette.key
            case .keyword, .heading: return EditorPalette.keyword
            case .controlKeyword: return EditorPalette.controlKeyword
            case .string: return EditorPalette.string
            case .number: return EditorPalette.number
            case .type: return EditorPalette.type
            case .variable: return EditorPalette.variable
            case .punctuation: return EditorPalette.punctuation
            }
        }
    }

    struct Span {
        let range: NSRange
        let kind: TokenKind
    }

    static func highlight(textStorage: NSTextStorage, language: CodeLanguage, baseFont: NSFont) {
        let string = textStorage.string
        let totalLen = (string as NSString).length
        guard totalLen > 0 else { return }

        // Guard against massive files (> 250k UTF-16 chars)
        let highlightLen = min(totalLen, 250_000)
        let fullRange = NSRange(location: 0, length: totalLen)

        let boldFont = NSFont.monospacedSystemFont(ofSize: baseFont.pointSize, weight: .bold)

        textStorage.beginEditing()
        textStorage.setAttributes([
            .font: baseFont,
            .foregroundColor: EditorPalette.plain
        ], range: fullRange)

        let units = Array(string.utf16.prefix(highlightLen))
        let spans = scan(units: units, language: language)

        for span in spans {
            guard span.range.location + span.range.length <= totalLen else { continue }
            switch span.kind {
            case .comment:
                textStorage.addAttributes([
                    .foregroundColor: span.kind.color,
                    .obliqueness: 0.12
                ], range: span.range)
            case .heading:
                textStorage.addAttributes([
                    .foregroundColor: span.kind.color,
                    .font: boldFont
                ], range: span.range)
            default:
                textStorage.addAttribute(.foregroundColor, value: span.kind.color, range: span.range)
            }
        }
        textStorage.endEditing()
    }

    // MARK: - Scanner Dispatch

    private static func scan(units: [UInt16], language: CodeLanguage) -> [Span] {
        switch language {
        case .env:
            return scanEnv(units)
        case .json:
            return scanJSON(units)
        case .javascript, .typescript, .swift, .go, .rust:
            return scanCFamily(units, language: language)
        case .shell, .nginx, .yaml, .toml, .ini, .python, .docker:
            return scanHashConfig(units, language: language)
        case .css:
            return scanCSS(units)
        case .html:
            return scanHTML(units)
        case .sql:
            return scanSQL(units)
        case .markdown:
            return scanMarkdown(units)
        case .plainText:
            return scanPlainText(units)
        }
    }

    // MARK: - Helpers

    private static func isSpace(_ u: UInt16) -> Bool { u == 0x20 || u == 0x09 }
    private static func isNewline(_ u: UInt16) -> Bool { u == 0x0A || u == 0x0D }
    private static func isDigit(_ u: UInt16) -> Bool { u >= 0x30 && u <= 0x39 }
    private static func isAlpha(_ u: UInt16) -> Bool { (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) }
    private static func isUpper(_ u: UInt16) -> Bool { u >= 0x41 && u <= 0x5A }
    private static func isIdentStart(_ u: UInt16) -> Bool { isAlpha(u) || u == 0x5F || u == 0x24 }
    private static func isIdentCont(_ u: UInt16) -> Bool { isAlpha(u) || isDigit(u) || u == 0x5F }

    private static func asciiString(_ units: [UInt16], _ range: Range<Int>) -> String {
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(range.count)
        for idx in range {
            if let s = UnicodeScalar(units[idx]) {
                scalars.append(s)
            }
        }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func matchWord(_ units: [UInt16], at index: Int, word: [UInt16]) -> Bool {
        guard index + word.count <= units.count else { return false }
        for offset in 0..<word.count {
            if units[index + offset] != word[offset] { return false }
        }
        return true
    }

    private static func scanLineEnd(_ units: [UInt16], from start: Int) -> Int {
        var i = start
        while i < units.count && !isNewline(units[i]) { i += 1 }
        return i
    }

    private static func scanQuotedString(_ units: [UInt16], from start: Int, quote: UInt16, multiline: Bool = false) -> Int {
        var i = start + 1
        while i < units.count {
            let u = units[i]
            if !multiline && isNewline(u) { break }
            if u == 0x5C { // backslash
                i += 2
                continue
            }
            if u == quote {
                return i + 1
            }
            i += 1
        }
        return i
    }

    private static func scanVariableInterpolations(_ units: [UInt16], start: Int, end: Int, spans: inout [Span]) {
        var i = start
        while i < end {
            if units[i] == 0x24 { // '$'
                if i + 1 < end && units[i + 1] == 0x7B { // '${'
                    var j = i + 2
                    while j < end && units[j] != 0x7D && !isNewline(units[j]) { j += 1 }
                    if j < end && units[j] == 0x7D { j += 1 }
                    spans.append(Span(range: NSRange(location: i, length: j - i), kind: .variable))
                    i = j
                    continue
                } else if i + 1 < end && (isAlpha(units[i + 1]) || units[i + 1] == 0x5F) {
                    var j = i + 2
                    while j < end && (isAlpha(units[j]) || isDigit(units[j]) || units[j] == 0x5F) { j += 1 }
                    spans.append(Span(range: NSRange(location: i, length: j - i), kind: .variable))
                    i = j
                    continue
                }
            }
            i += 1
        }
    }

    // MARK: - .env Scanner

    private static let exportBytes: [UInt16] = Array("export".utf16)

    private static func scanEnv(_ units: [UInt16]) -> [Span] {
        var spans: [Span] = []
        let n = units.count
        var i = 0

        while i < n {
            let lineEnd = scanLineEnd(units, from: i)
            var p = i
            while p < lineEnd && isSpace(units[p]) { p += 1 }

            if p < lineEnd {
                if units[p] == 0x23 { // '#'
                    spans.append(Span(range: NSRange(location: p, length: lineEnd - p), kind: .comment))
                } else {
                    // Optional `export `
                    if matchWord(units, at: p, word: exportBytes) && p + 6 < lineEnd && isSpace(units[p + 6]) {
                        spans.append(Span(range: NSRange(location: p, length: 6), kind: .controlKeyword))
                        p += 6
                        while p < lineEnd && isSpace(units[p]) { p += 1 }
                    }

                    // Find '=' on this line
                    var eqIndex: Int? = nil
                    var scanIdx = p
                    while scanIdx < lineEnd {
                        if units[scanIdx] == 0x3D { // '='
                            eqIndex = scanIdx
                            break
                        }
                        if units[scanIdx] == 0x23 { // '#' before '=' -> comment
                            break
                        }
                        scanIdx += 1
                    }

                    if let eq = eqIndex {
                        // Trim trailing space on key
                        var keyEnd = eq
                        while keyEnd > p && isSpace(units[keyEnd - 1]) { keyEnd -= 1 }
                        if keyEnd > p {
                            spans.append(Span(range: NSRange(location: p, length: keyEnd - p), kind: .key))
                        }
                        spans.append(Span(range: NSRange(location: eq, length: 1), kind: .punctuation))

                        // Value portion
                        var valStart = eq + 1
                        while valStart < lineEnd && isSpace(units[valStart]) { valStart += 1 }
                        if valStart < lineEnd {
                            let first = units[valStart]
                            if first == 0x22 || first == 0x27 { // '"' or "'"
                                let strEnd = min(lineEnd, scanQuotedString(units, from: valStart, quote: first))
                                spans.append(Span(range: NSRange(location: valStart, length: strEnd - valStart), kind: .string))
                                if first == 0x22 {
                                    scanVariableInterpolations(units, start: valStart + 1, end: max(valStart + 1, strEnd - 1), spans: &spans)
                                }
                                var after = strEnd
                                while after < lineEnd && isSpace(units[after]) { after += 1 }
                                if after < lineEnd && units[after] == 0x23 {
                                    spans.append(Span(range: NSRange(location: after, length: lineEnd - after), kind: .comment))
                                }
                            } else if first == 0x23 { // empty value followed by '# comment'
                                spans.append(Span(range: NSRange(location: valStart, length: lineEnd - valStart), kind: .comment))
                            } else {
                                // Unquoted value: check for whitespace + '#'
                                var commentStart: Int? = nil
                                var k = valStart
                                while k < lineEnd {
                                    if units[k] == 0x23 && k > valStart && isSpace(units[k - 1]) {
                                        commentStart = k
                                        break
                                    }
                                    k += 1
                                }
                                var valEnd = commentStart ?? lineEnd
                                while valEnd > valStart && isSpace(units[valEnd - 1]) { valEnd -= 1 }
                                if valEnd > valStart {
                                    let rawVal = asciiString(units, valStart..<valEnd)
                                    let lowerVal = rawVal.lowercased()
                                    if lowerVal == "true" || lowerVal == "false" || lowerVal == "null" {
                                        spans.append(Span(range: NSRange(location: valStart, length: valEnd - valStart), kind: .keyword))
                                    } else if Double(rawVal) != nil {
                                        spans.append(Span(range: NSRange(location: valStart, length: valEnd - valStart), kind: .number))
                                    } else {
                                        spans.append(Span(range: NSRange(location: valStart, length: valEnd - valStart), kind: .string))
                                        scanVariableInterpolations(units, start: valStart, end: valEnd, spans: &spans)
                                    }
                                }
                                if let commentStart {
                                    spans.append(Span(range: NSRange(location: commentStart, length: lineEnd - commentStart), kind: .comment))
                                }
                            }
                        }
                    } else if scanIdx < lineEnd && units[scanIdx] == 0x23 {
                        spans.append(Span(range: NSRange(location: scanIdx, length: lineEnd - scanIdx), kind: .comment))
                    }
                }
            }

            i = lineEnd
            if i < n && units[i] == 0x0D { i += 1 }
            if i < n && units[i] == 0x0A { i += 1 }
        }
        return spans
    }

    // MARK: - JSON / JSONC Scanner

    private static func scanJSON(_ units: [UInt16]) -> [Span] {
        var spans: [Span] = []
        let n = units.count
        var i = 0

        while i < n {
            let u = units[i]
            if u == 0x2F && i + 1 < n { // '/'
                if units[i + 1] == 0x2F { // '//'
                    let end = scanLineEnd(units, from: i)
                    spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                    i = end
                    continue
                } else if units[i + 1] == 0x2A { // '/*'
                    var j = i + 2
                    while j + 1 < n && !(units[j] == 0x2A && units[j + 1] == 0x2F) { j += 1 }
                    let end = (j + 1 < n) ? j + 2 : n
                    spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                    i = end
                    continue
                }
            }

            if u == 0x22 { // '"'
                let end = scanQuotedString(units, from: i, quote: 0x22)
                var look = end
                while look < n && (isSpace(units[look]) || isNewline(units[look])) { look += 1 }
                let isKey = look < n && units[look] == 0x3A // ':'
                spans.append(Span(range: NSRange(location: i, length: end - i), kind: isKey ? .key : .string))
                i = end
                continue
            }

            if isDigit(u) || (u == 0x2D && i + 1 < n && isDigit(units[i + 1])) {
                let start = i
                if u == 0x2D { i += 1 }
                while i < n && (isDigit(units[i]) || units[i] == 0x2E || units[i] == 0x65 || units[i] == 0x45 || units[i] == 0x2B || units[i] == 0x2D) {
                    i += 1
                }
                spans.append(Span(range: NSRange(location: start, length: i - start), kind: .number))
                continue
            }

            if isAlpha(u) {
                let start = i
                while i < n && isAlpha(units[i]) { i += 1 }
                let word = asciiString(units, start..<i)
                if word == "true" || word == "false" || word == "null" {
                    spans.append(Span(range: NSRange(location: start, length: i - start), kind: .keyword))
                }
                continue
            }

            if u == 0x7B || u == 0x7D || u == 0x5B || u == 0x5D || u == 0x3A || u == 0x2C {
                spans.append(Span(range: NSRange(location: i, length: 1), kind: .punctuation))
            }

            i += 1
        }
        return spans
    }

    // MARK: - C-Family Scanner (JS / TS / Swift / Go / Rust)

    private static let cControlKeywords: Set<String> = [
        "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue",
        "return", "throw", "try", "catch", "finally", "import", "export", "from", "as", "async",
        "await", "yield", "guard", "defer", "in", "where", "match", "loop", "use"
    ]

    private static let cDeclKeywords: Set<String> = [
        "const", "let", "var", "function", "class", "struct", "enum", "protocol", "interface",
        "type", "extension", "func", "fn", "pub", "impl", "trait", "package", "mod", "crate",
        "new", "this", "self", "Self", "super", "true", "false", "null", "nil", "undefined",
        "typeof", "instanceof", "void", "static", "private", "public", "internal", "fileprivate",
        "open", "final", "override", "mut", "ref", "go", "chan", "select", "range", "map",
        "throws", "rethrows", "init", "deinit", "some", "any", "implements", "extends"
    ]

    private static func scanCFamily(_ units: [UInt16], language: CodeLanguage) -> [Span] {
        var spans: [Span] = []
        let n = units.count
        var i = 0

        while i < n {
            let u = units[i]

            if u == 0x2F && i + 1 < n {
                if units[i + 1] == 0x2F { // '//'
                    let end = scanLineEnd(units, from: i)
                    spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                    i = end
                    continue
                } else if units[i + 1] == 0x2A { // '/*'
                    var j = i + 2
                    while j + 1 < n && !(units[j] == 0x2A && units[j + 1] == 0x2F) { j += 1 }
                    let end = (j + 1 < n) ? j + 2 : n
                    spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                    i = end
                    continue
                }
            }

            if u == 0x22 || u == 0x27 || (u == 0x60 && (language == .javascript || language == .typescript)) {
                let multiline = (u == 0x60)
                let end = scanQuotedString(units, from: i, quote: u, multiline: multiline)
                spans.append(Span(range: NSRange(location: i, length: end - i), kind: .string))
                i = end
                continue
            }

            if isDigit(u) {
                let start = i
                while i < n && (isDigit(units[i]) || isAlpha(units[i]) || units[i] == 0x2E || units[i] == 0x5F) {
                    i += 1
                }
                spans.append(Span(range: NSRange(location: start, length: i - start), kind: .number))
                continue
            }

            if isIdentStart(u) {
                let start = i
                i += 1
                while i < n && isIdentCont(units[i]) { i += 1 }
                let word = asciiString(units, start..<i)
                if cControlKeywords.contains(word) {
                    spans.append(Span(range: NSRange(location: start, length: i - start), kind: .controlKeyword))
                } else if cDeclKeywords.contains(word) {
                    spans.append(Span(range: NSRange(location: start, length: i - start), kind: .keyword))
                } else if isUpper(u) {
                    spans.append(Span(range: NSRange(location: start, length: i - start), kind: .type))
                }
                continue
            }

            if u == 0x7B || u == 0x7D || u == 0x5B || u == 0x5D || u == 0x28 || u == 0x29 || u == 0x3B || u == 0x2C {
                spans.append(Span(range: NSRange(location: i, length: 1), kind: .punctuation))
            }

            i += 1
        }
        return spans
    }

    // MARK: - Hash Config / Script Scanner (.sh, .nginx, .yaml, .toml, .ini, .py, .docker)

    private static let shellKeywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac",
        "in", "function", "return", "export", "local", "readonly", "source", "echo", "printf",
        "exit", "cd", "set", "unset", "shift", "trap", "true", "false"
    ]

    private static let pythonKeywords: Set<String> = [
        "def", "class", "import", "from", "as", "return", "if", "elif", "else", "for", "while",
        "break", "continue", "try", "except", "finally", "raise", "with", "pass", "yield",
        "lambda", "async", "await", "True", "False", "None", "and", "or", "not", "in", "is", "self"
    ]

    private static let nginxKeywords: Set<String> = [
        "server", "http", "events", "location", "upstream", "stream", "map", "geo", "types",
        "listen", "server_name", "root", "index", "proxy_pass", "proxy_set_header", "proxy_http_version",
        "proxy_read_timeout", "proxy_connect_timeout", "proxy_send_timeout", "proxy_buffering",
        "ssl_certificate", "ssl_certificate_key", "ssl_protocols", "ssl_ciphers", "ssl_prefer_server_ciphers",
        "return", "rewrite", "include", "error_page", "access_log", "error_log", "client_max_body_size",
        "gzip", "gzip_types", "add_header", "try_files", "if", "set", "expires", "alias", "deny", "allow",
        "on", "off"
    ]

    private static let dockerKeywords: Set<String> = [
        "FROM", "RUN", "CMD", "LABEL", "EXPOSE", "ENV", "ADD", "COPY", "ENTRYPOINT", "VOLUME",
        "USER", "WORKDIR", "ARG", "ONBUILD", "STOPSIGNAL", "HEALTHCHECK", "SHELL", "AS"
    ]

    private static func scanHashConfig(_ units: [UInt16], language: CodeLanguage) -> [Span] {
        var spans: [Span] = []
        let n = units.count
        var i = 0

        while i < n {
            let u = units[i]

            // Line-start checks for INI sections / YAML keys / INI ';' comments
            let atLineStart = (i == 0 || isNewline(units[i - 1]))
            if atLineStart {
                var p = i
                while p < n && isSpace(units[p]) { p += 1 }
                if language == .ini && p < n && units[p] == 0x3B { // ';'
                    let end = scanLineEnd(units, from: p)
                    spans.append(Span(range: NSRange(location: p, length: end - p), kind: .comment))
                    i = end
                    continue
                }
                if (language == .toml || language == .ini) && p < n && units[p] == 0x5B { // '[' section
                    let lineEnd = scanLineEnd(units, from: p)
                    var close = p + 1
                    while close < lineEnd && units[close] != 0x5D { close += 1 }
                    if close < lineEnd {
                        spans.append(Span(range: NSRange(location: p, length: close - p + 1), kind: .type))
                        i = close + 1
                        continue
                    }
                }
                if language == .yaml || language == .toml || language == .ini {
                    let lineEnd = scanLineEnd(units, from: p)
                    if p < lineEnd && units[p] != 0x23 {
                        // Look for key: or key=
                        var k = p
                        if language == .yaml && k + 1 < lineEnd && units[k] == 0x2D && isSpace(units[k + 1]) {
                            spans.append(Span(range: NSRange(location: k, length: 1), kind: .punctuation))
                            k += 2
                            while k < lineEnd && isSpace(units[k]) { k += 1 }
                        }
                        var sepPos: Int? = nil
                        var scan = k
                        let sepChar: UInt16 = (language == .yaml) ? 0x3A : 0x3D
                        while scan < lineEnd {
                            if units[scan] == 0x23 || units[scan] == 0x22 || units[scan] == 0x27 { break }
                            if units[scan] == sepChar {
                                if language != .yaml || scan + 1 == lineEnd || isSpace(units[scan + 1]) {
                                    sepPos = scan
                                    break
                                }
                            }
                            scan += 1
                        }
                        if let sep = sepPos {
                            var keyEnd = sep
                            while keyEnd > k && isSpace(units[keyEnd - 1]) { keyEnd -= 1 }
                            if keyEnd > k {
                                spans.append(Span(range: NSRange(location: k, length: keyEnd - k), kind: .key))
                                spans.append(Span(range: NSRange(location: sep, length: 1), kind: .punctuation))
                                i = sep + 1
                                continue
                            }
                        }
                    }
                }
            }

            if u == 0x23 { // '#'
                let end = scanLineEnd(units, from: i)
                spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                i = end
                continue
            }

            if u == 0x22 || u == 0x27 || (u == 0x60 && language == .shell) {
                let end = scanQuotedString(units, from: i, quote: u)
                spans.append(Span(range: NSRange(location: i, length: end - i), kind: .string))
                if u == 0x22 && (language == .shell || language == .nginx || language == .docker) {
                    scanVariableInterpolations(units, start: i + 1, end: max(i + 1, end - 1), spans: &spans)
                }
                i = end
                continue
            }

            if u == 0x24 && (language == .shell || language == .nginx || language == .docker) { // '$'
                if i + 1 < n && units[i + 1] == 0x7B {
                    var j = i + 2
                    while j < n && units[j] != 0x7D && !isNewline(units[j]) { j += 1 }
                    if j < n && units[j] == 0x7D { j += 1 }
                    spans.append(Span(range: NSRange(location: i, length: j - i), kind: .variable))
                    i = j
                    continue
                } else if i + 1 < n && (isAlpha(units[i + 1]) || units[i + 1] == 0x5F || isDigit(units[i + 1])) {
                    var j = i + 2
                    while j < n && (isAlpha(units[j]) || isDigit(units[j]) || units[j] == 0x5F) { j += 1 }
                    spans.append(Span(range: NSRange(location: i, length: j - i), kind: .variable))
                    i = j
                    continue
                }
            }

            if isDigit(u) {
                let start = i
                while i < n && (isDigit(units[i]) || units[i] == 0x2E) { i += 1 }
                spans.append(Span(range: NSRange(location: start, length: i - start), kind: .number))
                continue
            }

            if isAlpha(u) || u == 0x5F {
                let start = i
                i += 1
                while i < n && (isAlpha(units[i]) || isDigit(units[i]) || units[i] == 0x5F || (language == .nginx && units[i] == 0x2D)) {
                    i += 1
                }
                let word = asciiString(units, start..<i)
                switch language {
                case .shell:
                    if shellKeywords.contains(word) {
                        spans.append(Span(range: NSRange(location: start, length: i - start), kind: .keyword))
                    }
                case .python:
                    if pythonKeywords.contains(word) {
                        spans.append(Span(range: NSRange(location: start, length: i - start), kind: .keyword))
                    }
                case .nginx:
                    if nginxKeywords.contains(word) {
                        spans.append(Span(range: NSRange(location: start, length: i - start), kind: .keyword))
                    }
                case .docker:
                    if dockerKeywords.contains(word.uppercased()) {
                        spans.append(Span(range: NSRange(location: start, length: i - start), kind: .keyword))
                    }
                case .yaml, .toml:
                    let lower = word.lowercased()
                    if lower == "true" || lower == "false" || lower == "null" {
                        spans.append(Span(range: NSRange(location: start, length: i - start), kind: .keyword))
                    }
                default:
                    break
                }
                continue
            }

            if u == 0x7B || u == 0x7D || u == 0x5B || u == 0x5D || u == 0x3B {
                spans.append(Span(range: NSRange(location: i, length: 1), kind: .punctuation))
            }

            i += 1
        }
        return spans
    }

    // MARK: - CSS Scanner

    private static func scanCSS(_ units: [UInt16]) -> [Span] {
        var spans: [Span] = []
        let n = units.count
        var i = 0

        while i < n {
            let u = units[i]
            if u == 0x2F && i + 1 < n {
                if units[i + 1] == 0x2A { // '/*'
                    var j = i + 2
                    while j + 1 < n && !(units[j] == 0x2A && units[j + 1] == 0x2F) { j += 1 }
                    let end = (j + 1 < n) ? j + 2 : n
                    spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                    i = end
                    continue
                } else if units[i + 1] == 0x2F {
                    let end = scanLineEnd(units, from: i)
                    spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                    i = end
                    continue
                }
            }
            if u == 0x22 || u == 0x27 {
                let end = scanQuotedString(units, from: i, quote: u)
                spans.append(Span(range: NSRange(location: i, length: end - i), kind: .string))
                i = end
                continue
            }
            if u == 0x40 { // '@media' etc.
                let start = i
                i += 1
                while i < n && (isAlpha(units[i]) || units[i] == 0x2D) { i += 1 }
                spans.append(Span(range: NSRange(location: start, length: i - start), kind: .controlKeyword))
                continue
            }
            if isDigit(u) {
                let start = i
                while i < n && (isDigit(units[i]) || isAlpha(units[i]) || units[i] == 0x2E || units[i] == 0x25) { i += 1 }
                spans.append(Span(range: NSRange(location: start, length: i - start), kind: .number))
                continue
            }
            if isAlpha(u) || u == 0x2D {
                let start = i
                while i < n && (isAlpha(units[i]) || isDigit(units[i]) || units[i] == 0x2D || units[i] == 0x5F) { i += 1 }
                var look = i
                while look < n && isSpace(units[look]) { look += 1 }
                if look < n && units[look] == 0x3A {
                    spans.append(Span(range: NSRange(location: start, length: i - start), kind: .key))
                }
                continue
            }
            i += 1
        }
        return spans
    }

    // MARK: - HTML / XML Scanner

    private static let htmlCommentStart: [UInt16] = Array("<!--".utf16)
    private static let htmlCommentEnd: [UInt16] = Array("-->".utf16)

    private static func scanHTML(_ units: [UInt16]) -> [Span] {
        var spans: [Span] = []
        let n = units.count
        var i = 0

        while i < n {
            if matchWord(units, at: i, word: htmlCommentStart) {
                var j = i + 4
                while j + 2 < n && !matchWord(units, at: j, word: htmlCommentEnd) { j += 1 }
                let end = (j + 2 < n) ? j + 3 : n
                spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                i = end
                continue
            }
            if units[i] == 0x3C { // '<'
                let openEnd = (i + 1 < n && (units[i + 1] == 0x2F || units[i + 1] == 0x3F || units[i + 1] == 0x21)) ? i + 2 : i + 1
                spans.append(Span(range: NSRange(location: i, length: openEnd - i), kind: .punctuation))
                i = openEnd
                if i < n && (isAlpha(units[i]) || isDigit(units[i])) {
                    let tagStart = i
                    while i < n && (isAlpha(units[i]) || isDigit(units[i]) || units[i] == 0x2D || units[i] == 0x3A) { i += 1 }
                    spans.append(Span(range: NSRange(location: tagStart, length: i - tagStart), kind: .keyword))
                }
                // Inside tag
                while i < n && units[i] != 0x3E {
                    if units[i] == 0x22 || units[i] == 0x27 {
                        let end = scanQuotedString(units, from: i, quote: units[i], multiline: true)
                        spans.append(Span(range: NSRange(location: i, length: end - i), kind: .string))
                        i = end
                        continue
                    }
                    if isAlpha(units[i]) {
                        let attrStart = i
                        while i < n && (isAlpha(units[i]) || isDigit(units[i]) || units[i] == 0x2D || units[i] == 0x3A) { i += 1 }
                        spans.append(Span(range: NSRange(location: attrStart, length: i - attrStart), kind: .key))
                        continue
                    }
                    if units[i] == 0x2F && i + 1 < n && units[i + 1] == 0x3E {
                        spans.append(Span(range: NSRange(location: i, length: 2), kind: .punctuation))
                        i += 2
                        break
                    }
                    i += 1
                }
                if i < n && units[i] == 0x3E {
                    spans.append(Span(range: NSRange(location: i, length: 1), kind: .punctuation))
                    i += 1
                }
                continue
            }
            i += 1
        }
        return spans
    }

    // MARK: - SQL Scanner

    private static let sqlKeywords: Set<String> = [
        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE",
        "CREATE", "ALTER", "DROP", "TABLE", "INDEX", "VIEW", "DATABASE", "JOIN", "LEFT",
        "RIGHT", "INNER", "OUTER", "FULL", "ON", "AS", "AND", "OR", "NOT", "NULL", "IS",
        "IN", "LIKE", "ILIKE", "BETWEEN", "ORDER", "BY", "GROUP", "HAVING", "LIMIT",
        "OFFSET", "DISTINCT", "UNION", "ALL", "PRIMARY", "KEY", "FOREIGN", "REFERENCES",
        "DEFAULT", "TRUE", "FALSE", "CASE", "WHEN", "THEN", "ELSE", "END", "EXISTS", "BEGIN", "COMMIT"
    ]

    private static func scanSQL(_ units: [UInt16]) -> [Span] {
        var spans: [Span] = []
        let n = units.count
        var i = 0

        while i < n {
            let u = units[i]
            if u == 0x2D && i + 1 < n && units[i + 1] == 0x2D { // '--'
                let end = scanLineEnd(units, from: i)
                spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                i = end
                continue
            }
            if u == 0x2F && i + 1 < n && units[i + 1] == 0x2A { // '/*'
                var j = i + 2
                while j + 1 < n && !(units[j] == 0x2A && units[j + 1] == 0x2F) { j += 1 }
                let end = (j + 1 < n) ? j + 2 : n
                spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                i = end
                continue
            }
            if u == 0x27 {
                let end = scanQuotedString(units, from: i, quote: 0x27, multiline: true)
                spans.append(Span(range: NSRange(location: i, length: end - i), kind: .string))
                i = end
                continue
            }
            if isDigit(u) {
                let start = i
                while i < n && (isDigit(units[i]) || units[i] == 0x2E) { i += 1 }
                spans.append(Span(range: NSRange(location: start, length: i - start), kind: .number))
                continue
            }
            if isAlpha(u) || u == 0x5F {
                let start = i
                while i < n && (isAlpha(units[i]) || isDigit(units[i]) || units[i] == 0x5F) { i += 1 }
                let word = asciiString(units, start..<i).uppercased()
                if sqlKeywords.contains(word) {
                    spans.append(Span(range: NSRange(location: start, length: i - start), kind: .keyword))
                }
                continue
            }
            i += 1
        }
        return spans
    }

    // MARK: - Markdown Scanner

    private static func scanMarkdown(_ units: [UInt16]) -> [Span] {
        var spans: [Span] = []
        let n = units.count
        var i = 0
        var inCodeFence = false

        while i < n {
            if matchWord(units, at: i, word: htmlCommentStart) {
                var j = i + 4
                while j + 2 < n && !matchWord(units, at: j, word: htmlCommentEnd) { j += 1 }
                let end = (j + 2 < n) ? j + 3 : n
                spans.append(Span(range: NSRange(location: i, length: end - i), kind: .comment))
                i = end
                continue
            }

            let atLineStart = (i == 0 || isNewline(units[i - 1]))
            if atLineStart {
                let lineEnd = scanLineEnd(units, from: i)
                var p = i
                while p < lineEnd && isSpace(units[p]) { p += 1 }
                if p + 2 < lineEnd && units[p] == 0x60 && units[p + 1] == 0x60 && units[p + 2] == 0x60 {
                    inCodeFence.toggle()
                    spans.append(Span(range: NSRange(location: p, length: lineEnd - p), kind: .punctuation))
                    i = lineEnd
                    if i < n && units[i] == 0x0D { i += 1 }
                    if i < n && units[i] == 0x0A { i += 1 }
                    continue
                }
                if inCodeFence {
                    spans.append(Span(range: NSRange(location: i, length: lineEnd - i), kind: .string))
                    i = lineEnd
                    if i < n && units[i] == 0x0D { i += 1 }
                    if i < n && units[i] == 0x0A { i += 1 }
                    continue
                }
                if p < lineEnd && units[p] == 0x23 { // Heading
                    spans.append(Span(range: NSRange(location: p, length: lineEnd - p), kind: .heading))
                    i = lineEnd
                    if i < n && units[i] == 0x0D { i += 1 }
                    if i < n && units[i] == 0x0A { i += 1 }
                    continue
                }
            }

            if units[i] == 0x60 { // inline code
                let start = i
                i += 1
                while i < n && units[i] != 0x60 && !isNewline(units[i]) { i += 1 }
                if i < n && units[i] == 0x60 { i += 1 }
                spans.append(Span(range: NSRange(location: start, length: i - start), kind: .string))
                continue
            }

            i += 1
        }
        return spans
    }

    // MARK: - Plain Text Scanner (highlight # comments so Cmd+/ looks commented)

    private static func scanPlainText(_ units: [UInt16]) -> [Span] {
        var spans: [Span] = []
        let n = units.count
        var i = 0
        while i < n {
            let lineEnd = scanLineEnd(units, from: i)
            var p = i
            while p < lineEnd && isSpace(units[p]) { p += 1 }
            if p < lineEnd && units[p] == 0x23 {
                spans.append(Span(range: NSRange(location: p, length: lineEnd - p), kind: .comment))
            }
            i = lineEnd
            if i < n && units[i] == 0x0D { i += 1 }
            if i < n && units[i] == 0x0A { i += 1 }
        }
        return spans
    }
}

// MARK: - Line Number Gutter (NSRulerView)

final class LineNumberRulerView: NSRulerView {
    weak var codeTextView: CodeTextView?
    private let gutterFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)

    init(scrollView: NSScrollView, textView: CodeTextView) {
        self.codeTextView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        self.clientView = textView
        self.ruleThickness = 40
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateThickness() {
        guard let textView = codeTextView else { return }
        let lineCount = max(1, textView.string.reduce(1) { $1 == "\n" ? $0 + 1 : $0 })
        let digits = max(2, String(lineCount).count)
        let desired = CGFloat(digits) * 7.5 + 18
        if abs(ruleThickness - desired) > 1 {
            ruleThickness = desired
        }
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        EditorPalette.gutterBackground.setFill()
        bounds.fill()

        EditorPalette.gutterBorder.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()

        guard let textView = codeTextView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              let scrollView = scrollView else { return }

        let visibleRect = scrollView.contentView.bounds
        let containerOrigin = textView.textContainerOrigin
        let nsText = textView.string as NSString
        let totalLen = nsText.length

        let selectionLoc = min(textView.selectedRange().location, totalLen)
        let activeLineRange = nsText.lineRange(for: NSRange(location: selectionLoc, length: 0))

        // Find first visible glyph index
        let translatedRect = visibleRect.offsetBy(dx: -containerOrigin.x, dy: -containerOrigin.y)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: translatedRect, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        var index = charRange.location
        let maxCharIndex = min(totalLen, NSMaxRange(charRange))

        if index < totalLen {
            index = nsText.lineRange(for: NSRange(location: index, length: 0)).location
        }

        // Count newlines before `index` for an exact 1-based line number
        var lineNumber = 1
        let countLimit = min(index, totalLen)
        if countLimit > 0 {
            for pos in 0..<countLimit {
                if nsText.character(at: pos) == 0x0A {
                    lineNumber += 1
                }
            }
        }

        let normalAttrs: [NSAttributedString.Key: Any] = [
            .font: gutterFont,
            .foregroundColor: EditorPalette.gutterText
        ]
        let activeAttrs: [NSAttributedString.Key: Any] = [
            .font: gutterFont,
            .foregroundColor: EditorPalette.gutterActiveText
        ]

        while index < maxCharIndex {
            let lineRange = nsText.lineRange(for: NSRange(location: index, length: 0))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: lineRange.location)
            var lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil, withoutAdditionalLayout: true)
            lineRect.origin.y += containerOrigin.y - visibleRect.origin.y

            let isActive = NSLocationInRange(lineRange.location, activeLineRange) || lineRange.location == activeLineRange.location
            let label = "\(lineNumber)" as NSString
            let attrs = isActive ? activeAttrs : normalAttrs
            let size = label.size(withAttributes: attrs)
            let drawY = lineRect.minY + (lineRect.height - size.height) / 2
            label.draw(at: NSPoint(x: ruleThickness - size.width - 10, y: drawY), withAttributes: attrs)

            lineNumber += 1
            index = NSMaxRange(lineRange)
        }

        // Draw extra trailing empty line number if document ends with newline or is empty
        if totalLen == 0 || (totalLen > 0 && nsText.character(at: totalLen - 1) == 0x0A) {
            var extraRect = layoutManager.extraLineFragmentRect
            if extraRect.height > 0 {
                extraRect.origin.y += containerOrigin.y - visibleRect.origin.y
                let isActive = selectionLoc == totalLen
                let label = "\(lineNumber)" as NSString
                let attrs = isActive ? activeAttrs : normalAttrs
                let size = label.size(withAttributes: attrs)
                let drawY = extraRect.minY + (extraRect.height - size.height) / 2
                label.draw(at: NSPoint(x: ruleThickness - size.width - 10, y: drawY), withAttributes: attrs)
            }
        }
    }
}

// MARK: - Custom NSTextView with VS Code Shortcuts & Behaviors

final class CodeTextView: NSTextView {
    var codeLanguage: CodeLanguage = .plainText
    var onSave: (() -> Void)?
    weak var lineRuler: LineNumberRulerView?

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)

        guard isEditable,
              let layoutManager = layoutManager else { return }

        let nsText = string as NSString
        let totalLen = nsText.length
        let loc = min(selectedRange().location, totalLen)

        var lineRect: NSRect = .zero
        if totalLen == 0 || (loc == totalLen && totalLen > 0 && nsText.character(at: totalLen - 1) == 0x0A) {
            lineRect = layoutManager.extraLineFragmentRect
        } else {
            let safeLoc = min(loc, max(0, totalLen - 1))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: safeLoc)
            lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil, withoutAdditionalLayout: true)
        }

        if lineRect.height > 0 {
            let origin = textContainerOrigin
            let highlightRect = NSRect(
                x: 0,
                y: lineRect.minY + origin.y,
                width: bounds.width,
                height: lineRect.height
            )
            if highlightRect.intersects(rect) {
                EditorPalette.currentLineHighlight.setFill()
                highlightRect.fill()
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else {
            return super.performKeyEquivalent(with: event)
        }

        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers ?? ""

        // Cmd + / -> Toggle Comment
        if mods == [.command] && chars == "/" {
            toggleComment()
            return true
        }

        // Cmd + ] -> Indent lines
        if mods == [.command] && chars == "]" {
            indentSelectedLines()
            return true
        }

        // Cmd + [ -> Outdent lines
        if mods == [.command] && chars == "[" {
            outdentSelectedLines()
            return true
        }

        // Cmd + S -> Save callback
        if mods == [.command] && chars.lowercased() == "s", let onSave {
            onSave()
            return true
        }

        return super.performKeyEquivalent(with: event)
    }

    override func insertTab(_ sender: Any?) {
        let sel = selectedRange()
        let nsText = string as NSString
        let spaces = String(repeating: " ", count: codeLanguage.tabWidth)

        if sel.length > 0 && nsText.substring(with: sel).contains("\n") {
            indentSelectedLines()
        } else if shouldChangeText(in: sel, replacementString: spaces) {
            replaceCharacters(in: sel, with: spaces)
            didChangeText()
        }
    }

    override func insertBacktab(_ sender: Any?) {
        outdentSelectedLines()
    }

    override func insertNewline(_ sender: Any?) {
        let sel = selectedRange()
        let nsText = string as NSString
        let lineRange = nsText.lineRange(for: NSRange(location: sel.location, length: 0))
        let linePrefix = nsText.substring(with: NSRange(location: lineRange.location, length: sel.location - lineRange.location))

        var indent = ""
        for ch in linePrefix {
            if ch == " " || ch == "\t" {
                indent.append(ch)
            } else {
                break
            }
        }

        // Auto-increase indent after opening bracket '{', '[', '('
        let trimmedBefore = linePrefix.trimmingCharacters(in: .whitespaces)
        let extraIndent = String(repeating: " ", count: codeLanguage.tabWidth)
        let opensBlock = trimmedBefore.hasSuffix("{") || trimmedBefore.hasSuffix("[") || trimmedBefore.hasSuffix("(")

        let nextUnit: UInt16? = sel.location < nsText.length ? nsText.character(at: sel.location) : nil

        let closesBlock = (trimmedBefore.hasSuffix("{") && nextUnit == 0x7D) ||
                          (trimmedBefore.hasSuffix("[") && nextUnit == 0x5D) ||
                          (trimmedBefore.hasSuffix("(") && nextUnit == 0x29)

        if closesBlock {
            let insertion = "\n" + indent + extraIndent + "\n" + indent
            if shouldChangeText(in: sel, replacementString: insertion) {
                replaceCharacters(in: sel, with: insertion)
                didChangeText()
                let caretPos = sel.location + 1 + indent.utf16.count + extraIndent.utf16.count
                setSelectedRange(NSRange(location: caretPos, length: 0))
            }
            return
        }

        let insertion = "\n" + indent + (opensBlock ? extraIndent : "")
        if shouldChangeText(in: sel, replacementString: insertion) {
            replaceCharacters(in: sel, with: insertion)
            didChangeText()
        }
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        // Wrap selection or auto-close pairs when no Cmd/Ctrl/Option modifiers are held
        if !mods.contains(.command) && !mods.contains(.control) && !mods.contains(.option),
           let chars = event.characters, chars.count == 1 {
            let ch = chars
            let pairs: [String: String] = [
                "{": "}",
                "[": "]",
                "(": ")",
                "\"": "\"",
                "'": "'",
                "`": "`"
            ]

            let sel = selectedRange()
            let nsText = string as NSString

            // Wrap selected text in pair
            if sel.length > 0, let close = pairs[ch] {
                let selected = nsText.substring(with: sel)
                let wrapped = ch + selected + close
                if shouldChangeText(in: sel, replacementString: wrapped) {
                    replaceCharacters(in: sel, with: wrapped)
                    didChangeText()
                    setSelectedRange(NSRange(location: sel.location + 1, length: sel.length))
                }
                return
            }

            // Overtype closing bracket/quote if already right under caret
            if sel.length == 0, sel.location < nsText.length {
                let nextChar = nsText.substring(with: NSRange(location: sel.location, length: 1))
                if [")", "]", "}", "\"", "'", "`"].contains(ch) && nextChar == ch {
                    setSelectedRange(NSRange(location: sel.location + 1, length: 0))
                    return
                }
            }

            // Auto-close brackets & double quotes (skip single quote after alphanumeric like "don't")
            if sel.length == 0, let close = pairs[ch] {
                let nextIsDelimiter: Bool = {
                    if sel.location >= nsText.length { return true }
                    let u = nsText.character(at: sel.location)
                    return u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D || u == 0x29 || u == 0x5D || u == 0x7D || u == 0x2C || u == 0x3B
                }()

                let prevIsWordChar: Bool = {
                    guard sel.location > 0 else { return false }
                    let u = nsText.character(at: sel.location - 1)
                    return (u >= 0x30 && u <= 0x39) || (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u == 0x5F
                }()

                let shouldAutoClose = nextIsDelimiter && !((ch == "'" || ch == "\"" || ch == "`") && prevIsWordChar)
                if shouldAutoClose {
                    let pair = ch + close
                    if shouldChangeText(in: sel, replacementString: pair) {
                        replaceCharacters(in: sel, with: pair)
                        didChangeText()
                        setSelectedRange(NSRange(location: sel.location + 1, length: 0))
                    }
                    return
                }
            }
        }

        super.keyDown(with: event)
    }

    // MARK: - Comment & Indent Actions

    func toggleComment() {
        guard isEditable else { return }
        let currentSel = selectedRange()
        guard let result = CodeCommenter.toggleComment(
            in: string,
            selectedRange: currentSel,
            syntax: codeLanguage.commentSyntax
        ) else { return }

        if shouldChangeText(in: result.replacementRange, replacementString: result.replacementText) {
            replaceCharacters(in: result.replacementRange, with: result.replacementText)
            didChangeText()
            setSelectedRange(result.newSelectedRange)
        }
    }

    func indentSelectedLines() {
        guard isEditable else { return }
        let sel = selectedRange()
        let nsText = string as NSString
        var query = sel
        if query.length > 0 && nsText.character(at: NSMaxRange(query) - 1) == 0x0A {
            query.length -= 1
        }
        let lineRange = nsText.lineRange(for: query)
        let block = nsText.substring(with: lineRange)
        let indent = String(repeating: " ", count: codeLanguage.tabWidth)

        var lines = block.components(separatedBy: "\n")
        let hasTrailingNL = block.hasSuffix("\n")
        if hasTrailingNL && lines.last == "" { lines.removeLast() }

        let updatedLines = lines.map { $0.isEmpty ? $0 : indent + $0 }
        let newBlock = updatedLines.joined(separator: "\n") + (hasTrailingNL ? "\n" : "")

        if shouldChangeText(in: lineRange, replacementString: newBlock) {
            replaceCharacters(in: lineRange, with: newBlock)
            didChangeText()
            if sel.length == 0 {
                let firstDelta = (lines.first?.isEmpty == false) ? indent.utf16.count : 0
                setSelectedRange(NSRange(location: sel.location + firstDelta, length: 0))
            } else {
                let newLen = (newBlock as NSString).length - (hasTrailingNL ? 1 : 0)
                setSelectedRange(NSRange(location: lineRange.location, length: max(0, newLen)))
            }
        }
    }

    func outdentSelectedLines() {
        guard isEditable else { return }
        let sel = selectedRange()
        let nsText = string as NSString
        var query = sel
        if query.length > 0 && nsText.character(at: NSMaxRange(query) - 1) == 0x0A {
            query.length -= 1
        }
        let lineRange = nsText.lineRange(for: query)
        let block = nsText.substring(with: lineRange)
        let tabW = codeLanguage.tabWidth

        var lines = block.components(separatedBy: "\n")
        let hasTrailingNL = block.hasSuffix("\n")
        if hasTrailingNL && lines.last == "" { lines.removeLast() }

        var firstRemoved = 0
        let updatedLines = lines.enumerated().map { idx, line -> String in
            if line.hasPrefix("\t") {
                if idx == 0 { firstRemoved = 1 }
                return String(line.dropFirst())
            }
            var spaces = 0
            for ch in line {
                if ch == " " && spaces < tabW {
                    spaces += 1
                } else {
                    break
                }
            }
            if idx == 0 { firstRemoved = spaces }
            return String(line.dropFirst(spaces))
        }

        let newBlock = updatedLines.joined(separator: "\n") + (hasTrailingNL ? "\n" : "")
        if shouldChangeText(in: lineRange, replacementString: newBlock) {
            replaceCharacters(in: lineRange, with: newBlock)
            didChangeText()
            if sel.length == 0 {
                let newLoc = max(lineRange.location, sel.location - firstRemoved)
                setSelectedRange(NSRange(location: newLoc, length: 0))
            } else {
                let newLen = (newBlock as NSString).length - (hasTrailingNL ? 1 : 0)
                setSelectedRange(NSRange(location: lineRange.location, length: max(0, newLen)))
            }
        }
    }
}

// MARK: - SwiftUI Representable

struct CodeEditorView: NSViewRepresentable {
    @Binding var text: String
    var language: CodeLanguage = .plainText
    var fontSize: CGFloat = 12
    var showLineNumbers: Bool = true
    var backgroundColor: NSColor = EditorPalette.background
    var isEditable: Bool = true
    var onSave: (() -> Void)? = nil

    init(
        text: Binding<String>,
        language: CodeLanguage = .plainText,
        fontSize: CGFloat = 12,
        showLineNumbers: Bool = true,
        backgroundColor: NSColor = EditorPalette.background,
        isEditable: Bool = true,
        onSave: (() -> Void)? = nil
    ) {
        self._text = text
        self.language = language
        self.fontSize = fontSize
        self.showLineNumbers = showLineNumbers
        self.backgroundColor = backgroundColor
        self.isEditable = isEditable
        self.onSave = onSave
    }

    init(
        text: Binding<String>,
        filename: String?,
        path: String? = nil,
        fontSize: CGFloat = 12,
        showLineNumbers: Bool = true,
        backgroundColor: NSColor = EditorPalette.background,
        isEditable: Bool = true,
        onSave: (() -> Void)? = nil
    ) {
        self._text = text
        self.language = CodeLanguage.detect(filename: filename, path: path)
        self.fontSize = fontSize
        self.showLineNumbers = showLineNumbers
        self.backgroundColor = backgroundColor
        self.isEditable = isEditable
        self.onSave = onSave
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeEditorView
        weak var textView: CodeTextView?
        weak var ruler: LineNumberRulerView?
        var isUpdatingFromSwiftUI = false
        var lastLanguage: CodeLanguage
        var lastFontSize: CGFloat
        var boundsObserver: NSObjectProtocol?

        init(_ parent: CodeEditorView) {
            self.parent = parent
            self.lastLanguage = parent.language
            self.lastFontSize = parent.fontSize
        }

        deinit {
            if let boundsObserver {
                NotificationCenter.default.removeObserver(boundsObserver)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingFromSwiftUI, let tv = textView else { return }
            let updated = tv.string
            applyHighlighting(to: tv)
            ruler?.updateThickness()
            ruler?.needsDisplay = true
            tv.needsDisplay = true

            if parent.text != updated {
                parent.text = updated
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let tv = textView else { return }
            tv.needsDisplay = true
            ruler?.needsDisplay = true
        }

        func applyHighlighting(to tv: CodeTextView) {
            guard let storage = tv.textStorage else { return }
            let font = NSFont.monospacedSystemFont(ofSize: parent.fontSize, weight: .regular)
            CodeSyntaxHighlighter.highlight(textStorage: storage, language: parent.language, baseFont: font)
            tv.typingAttributes = [
                .font: font,
                .foregroundColor: EditorPalette.plain
            ]
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = backgroundColor

        let textView = CodeTextView()
        textView.codeLanguage = language
        textView.onSave = onSave
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true

        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false

        textView.drawsBackground = true
        textView.backgroundColor = backgroundColor
        textView.insertionPointColor = EditorPalette.insertionPoint
        textView.selectedTextAttributes = [
            .backgroundColor: EditorPalette.selection
        ]

        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.font = font
        textView.textColor = EditorPalette.plain
        textView.typingAttributes = [
            .font: font,
            .foregroundColor: EditorPalette.plain
        ]

        textView.autoresizingMask = [.width]
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 4
        textView.textContainerInset = NSSize(width: 8, height: 10)

        textView.delegate = context.coordinator
        context.coordinator.textView = textView
        scrollView.documentView = textView

        let ruler = LineNumberRulerView(scrollView: scrollView, textView: textView)
        textView.lineRuler = ruler
        context.coordinator.ruler = ruler
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = showLineNumbers
        scrollView.rulersVisible = showLineNumbers

        scrollView.contentView.postsBoundsChangedNotifications = true
        context.coordinator.boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scrollView.contentView,
            queue: .main
        ) { [weak ruler] _ in
            ruler?.needsDisplay = true
        }

        context.coordinator.isUpdatingFromSwiftUI = true
        textView.string = text
        context.coordinator.applyHighlighting(to: textView)
        ruler.updateThickness()
        context.coordinator.isUpdatingFromSwiftUI = false

        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? CodeTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        textView.codeLanguage = language
        textView.onSave = onSave
        textView.isEditable = isEditable
        textView.backgroundColor = backgroundColor
        nsView.backgroundColor = backgroundColor

        if nsView.hasVerticalRuler != showLineNumbers {
            nsView.hasVerticalRuler = showLineNumbers
            nsView.rulersVisible = showLineNumbers
        }

        let needsTextUpdate = textView.string != text
        let needsRehighlight = coordinator.lastLanguage != language || coordinator.lastFontSize != fontSize

        if needsTextUpdate || needsRehighlight {
            coordinator.isUpdatingFromSwiftUI = true
            if needsTextUpdate {
                let prevSel = textView.selectedRange()
                textView.string = text
                let newLen = (text as NSString).length
                if prevSel.location <= newLen {
                    let clampedLen = min(prevSel.length, newLen - prevSel.location)
                    textView.setSelectedRange(NSRange(location: prevSel.location, length: clampedLen))
                }
            }
            coordinator.applyHighlighting(to: textView)
            coordinator.ruler?.updateThickness()
            coordinator.ruler?.needsDisplay = true
            coordinator.lastLanguage = language
            coordinator.lastFontSize = fontSize
            coordinator.isUpdatingFromSwiftUI = false
        }
    }
}
