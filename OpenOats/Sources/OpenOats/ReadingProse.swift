import SwiftUI

/// Add visual cues only to rendered prose. Keep links, code and original Markdown intact.
enum ReadingProse {
    private static let tokens = try? NSRegularExpression(pattern: #"""
    (?x)
    (https?://\S+|\b[\w.+-]+@[\w.-]+)
    |("[^"\n]+"|“[^”\n]+”)
    |(\([^()\n]+\))
    |(\b(?i:no|not|never|without|cannot|\w+n['’]t)\b)
    |(\b\d+(?:[.,:/-]\d+)*%?)
    |(\b(?i:and|or|but|because|unless|if|when|although|while|so)\b)
    |(\b(?:[A-Z]{2,}\w*|[A-Z][a-z]+(?:\x20+[A-Z][a-z]+)+|[A-Z][a-z]+[A-Z]\w*)\b)
    """#)

    static func format(_ markdown: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let input = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
        guard let tokens else { return input }
        var output = AttributedString()
        for run in input.runs {
            let slice = input[run.range]
            guard run.link == nil, run.inlinePresentationIntent?.contains(.code) != true else {
                output.append(AttributedString(slice))
                continue
            }
            let text = String(slice.characters)
            var cursor = text.startIndex
            for match in tokens.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard match.range(at: 1).location == NSNotFound,
                      let range = Range(match.range, in: text) else { continue }
                let word = String(text[range])
                let aside = match.range(at: 3).location != NSNotFound
                let join = match.range(at: 6).location != NSNotFound
                let prefix = text[cursor..<range.lowerBound]
                let indent = prefix.last == " " && (aside || (join && prefix.dropLast().last == ","))
                output.append(AttributedString(String(indent ? prefix.dropLast() : prefix), attributes: run.attributes))
                if indent { output.append(AttributedString("\n\u{2003}\u{2003}")) }
                var token = AttributedString(word, attributes: run.attributes)
                if aside { token.foregroundColor = Theme.ink2 }
                else if join { token.foregroundColor = Theme.interrupted }
                else if match.range(at: 4).location != NSNotFound {
                    token.foregroundColor = Theme.recording
                    token.inlinePresentationIntent = (run.inlinePresentationIntent ?? []).union(.stronglyEmphasized)
                } else if match.range(at: 5).location != NSNotFound { token.foregroundColor = Theme.attention }
                else if match.range(at: 2).location != NSNotFound { token.foregroundColor = Theme.quote }
                else { token.foregroundColor = Theme.them }
                output.append(token)
                cursor = range.upperBound
            }
            output.append(AttributedString(String(text[cursor...]), attributes: run.attributes))
        }
        return output
    }
}
