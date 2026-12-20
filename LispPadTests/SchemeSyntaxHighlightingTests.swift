//
//  SchemeSyntaxHighlightingTests.swift
//  LispPadTests
//
//  Created by Matthias Zenger on 30/10/2026.
//

import Testing
import UIKit
import SwiftUI
@testable import LispPad

/// Pins down how the editor colors Scheme code. The expected strings have one letter per UTF-16
/// code unit of the sample: `t` text, `p` parentheses and other delimiters, `l` literals (strings
/// and numbers), `c` comments, `i` documented identifiers.
///
/// The expectations were recorded from the editor's highlighter before it was moved into a shared
/// type, so they describe what it does rather than what it should do (digits inside identifiers,
/// for instance, are colored as they always were). String literals, `|...|` symbols and block
/// comments may span several lines.
@MainActor
struct SchemeSyntaxHighlightingTests {

  static let samples: [String] = [
    "(define (square x) (* x x)) ; squares",
    "(display \"hello world\") 42 3.14 -7",
    "'(a b #t #\\a) `(x ,y) #(1 2)",
    "{a [b]} |sym with spaces|",
    "(define x 1)\n; a comment\n(display \"multi\nline\")\n",
    "(display \"unterminated",
    "x1 2bar foo-bar! <=?",
    "; only a comment",
    "",
    "\"a\\\"b\" x",
    "#\\\" \"s\"",
    "#\\; x",
    "#\\( (a)",
    "#\\space)",
    "|a\"b| \"c\"",
    "#| a \"b |# \"c\"",
    "#| a\n|b|#\"c\"",
    "\"x\\\ny\" z",
    "#;(a)",
  ]

  static let expected: [String] = [
    "ptttttttpttttttttptptttttpptccccccccc",
    "pttttttttlllllllllllllptlltltllttl",
    "ppttttpttpptptppttptptppltlp",
    "pttptpptptttttttttttttttp",
    "ptttttttttlptccccccccccctpttttttttllllllllllllpt",
    "pttttttttlllllllllllll",
    "tltltttttttttttttttt",
    "cccccccccccccccc",
    "",
    "lllllltt",
    "ppttlll",
    "ppttt",
    "ppttptp",
    "pptttttp",
    "ptttptlll",
    "cccccccccctlll",
    "ccccccccclll",
    "lllllltt",
    "pcccc",
  ]

  /// One letter per UTF-16 unit, derived from the `foregroundColor` attribute.
  static func roles(of text: NSAttributedString, palette: SchemeSyntaxPalette) -> String {
    var result = ""
    for i in 0..<text.length {
      let color = text.attribute(.foregroundColor, at: i, effectiveRange: nil) as? UIColor
      // Text storages share equal attribute dictionaries, and the highlighter keeps equal
      // colors, so a color may be an equal color of another palette
      if color === palette.text {
        result += "t"
      } else if color === palette.parens {
        result += "p"
      } else if color === palette.literals {
        result += "l"
      } else if color === palette.comments {
        result += "c"
      } else if color === palette.docuIdent {
        result += "i"
      } else if color == palette.text {
        result += "t"
      } else if color == palette.parens {
        result += "p"
      } else if color == palette.literals {
        result += "l"
      } else if color == palette.comments {
        result += "c"
      } else if color == palette.docuIdent {
        result += "i"
      } else {
        result += "?"
      }
    }
    return result
  }

  /// The roles of the characters in an attributed string highlighted by the editor.
  static func roles(of text: NSAttributedString) -> String {
    let settings = UserSettings.standard
    return roles(of: text, palette: SchemeSyntaxPalette(text: settings.textColor,
                                                        parens: settings.parensColor,
                                                        literals: settings.literalsColor,
                                                        comments: settings.commentsColor,
                                                        docuIdent: settings.docuIdentColor))
  }

  static let palette = SchemeSyntaxPalette(text: UIColor(white: 0.1, alpha: 1.0),
                                           parens: UIColor(white: 0.2, alpha: 1.0),
                                           literals: UIColor(white: 0.3, alpha: 1.0),
                                           comments: UIColor(white: 0.4, alpha: 1.0),
                                           docuIdent: UIColor(white: 0.5, alpha: 1.0))

  /// Highlights `code` with `SchemeSyntaxHighlighter` directly. Identifiers in `documented` are
  /// marked up; the identifier markup is off if `documented` is `nil`.
  static func highlight(_ code: String, documented: Set<String>?) -> String {
    let text = NSMutableAttributedString(string: code)
    let isDocumented: ((String) -> Bool)? = documented.map { set in { set.contains($0) } }
    SchemeSyntaxHighlighter(palette: Self.palette, isDocumented: isDocumented)
      .highlight(text, code as NSString, NSRange(location: 0, length: text.length))
    return Self.roles(of: text, palette: Self.palette)
  }

  /// Runs `body` with syntax highlighting switched on and the lookup of documented identifiers
  /// switched off, so that the outcome does not depend on the documentation that was loaded.
  static func withPlainHighlighting<T>(_ body: () -> T) -> T {
    let settings = UserSettings.standard
    let highlight = settings.schemeHighlightSyntax
    let markup = settings.schemeMarkupIdent
    settings.schemeHighlightSyntax = true
    settings.schemeMarkupIdent = false
    defer {
      settings.schemeHighlightSyntax = highlight
      settings.schemeMarkupIdent = markup
    }
    return body()
  }

  static let docManager = DocumentationManager()

  @Test func editorHighlighting() {
    let result = Self.withPlainHighlighting { () -> [String] in
      let delegate = CodeEditorTextStorageDelegate(console: false,
                                                   editorType: .scheme,
                                                   docManager: Self.docManager)
      return Self.samples.map { sample in
        let storage = NSTextStorage(string: sample)
        delegate.highlight(storage)
        return Self.roles(of: storage)
      }
    }
    #expect(result.count == Self.expected.count)
    for (sample, (roles, expected)) in zip(Self.samples, zip(result, Self.expected)) {
      #expect(roles == expected, "unexpected roles for \(sample.debugDescription)")
    }
  }

  @Test func withoutIdentifierMarkup() {
    #expect(Self.highlight("(define (f x) x)", documented: nil)
              == "p" + "ttttttt" + "p" + "ttt" + "p" + "tt" + "p")
  }

  @Test func documentedIdentifiers() {
    let code = "(define (square x) (* x x)) ; squares"
    #expect(Self.highlight(code, documented: ["define", "*"])
              == "p" + "iiiiii" + "t" + "p" + "tttttttt" + "p" + "t" + "p" + "i" + "tttt" + "pp"
               + "t" + "ccccccccc")
  }

  @Test func documentedIdentifierAtEndOfTextAndLine() {
    #expect(Self.highlight("foo", documented: ["foo"]) == "iii")
    #expect(Self.highlight("foo\nbar", documented: ["foo"]) == "iiitttt")
    #expect(Self.highlight("foo\"x\"", documented: ["foo"]) == "iii" + "lll")
  }

  @Test func identifiersInStringsAndCommentsAreNotMarkedUp() {
    #expect(Self.highlight("\"define\" ; define", documented: ["define"])
              == "llllllll" + "t" + "cccccccc")
  }

  // MARK: - Lexical context

  /// One letter per UTF-16 unit for the lexical context of the character: `.` code, `s`tring
  /// literal, s`y`mbol, `b`lock comment, `l`ine comment, c`h`aracter literal, `x` closing
  /// delimiter.
  static func contexts(of text: NSAttributedString) -> String {
    var result = ""
    for i in 0..<text.length {
      switch text.schemeLexicalContext(at: i) {
        case .code:
          result += "."
        case .string:
          result += "s"
        case .symbol:
          result += "y"
        case .blockComment:
          result += "b"
        case .lineComment:
          result += "l"
        case .character:
          result += "h"
        case .closing:
          result += "x"
      }
    }
    return result
  }

  static func contexts(_ code: String) -> String {
    let text = NSMutableAttributedString(string: code)
    SchemeSyntaxHighlighter(palette: Self.palette, isDocumented: nil)
      .highlight(text, code as NSString, NSRange(location: 0, length: text.length))
    return Self.contexts(of: text)
  }

  @Test func lexicalContexts() {
    #expect(Self.contexts("(f \"a\nb\\\"\" ; c\n#\\( |s\n|)")
              == "..." + "ssssssx" + "." + "lll" + "." + "hhh" + "." + "yyyx" + ".")
    #expect(Self.contexts("#| x\n|# #\\space y") == "bbbbbbx" + "." + "hhhhhhh" + "..")
    #expect(Self.contexts("\"open\n") == "ssssss")
  }

  /// The highlighter continues a string literal, symbol or block comment that started before
  /// the highlighted range, and tells in which lexical context the range ends.
  @Test func highlightingFromLexicalContext() {
    let code = "a\"\nb\" c"
    let text = NSMutableAttributedString(string: code)
    let highlighter = SchemeSyntaxHighlighter(palette: Self.palette, isDocumented: nil)
    let first = highlighter.highlight(text, code as NSString, NSRange(location: 0, length: 3))
    #expect(first == .string)
    #expect(text.schemeLexicalContext(before: 3) == .string)
    let second = highlighter.highlight(text, code as NSString, NSRange(location: 3, length: 4),
                                       in: text.schemeLexicalContext(before: 3))
    #expect(second == .code)
    #expect(Self.roles(of: text, palette: Self.palette) == "tlllltt")
    #expect(Self.contexts(of: text) == ".sssx..")
    #expect(text.schemeLexicalContext(before: 5) == .code)
  }

  // MARK: - Incremental highlighting

  /// A deterministic pseudo-random number generator.
  struct Generator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
      self.state = self.state &* 6364136223846793005 &+ 1442695040888963407
      return self.state >> 17
    }
  }

  static let fragments = ["\"", "\n", "(", ")", ";", "|", "#|", "|#", "#\\", "\\", "abc", " ",
                          "\"str\"", "42", "car", "\n  ", "#\\\"", "(define (f x)\n  x)"]

  static func makeDelegate() -> CodeEditorTextStorageDelegate {
    return CodeEditorTextStorageDelegate(console: false,
                                         editorType: .scheme,
                                         docManager: Self.docManager)
  }

  /// Returns the differences between `storage`, which the delegate highlighted incrementally,
  /// and the same text highlighted at once.
  static func differencesToHighlightingAtOnce(_ storage: NSTextStorage,
                                              _ delegate: CodeEditorTextStorageDelegate)
      -> [String] {
    // The delegate has no pending highlighting, so it can highlight another text storage
    let reference = NSTextStorage(string: storage.string)
    delegate.highlight(reference)
    var differences: [String] = []
    if Self.contexts(of: storage) != Self.contexts(of: reference) {
      differences.append("contexts \(Self.contexts(of: storage)) != " +
                         "\(Self.contexts(of: reference))")
    }
    if Self.roles(of: storage) != Self.roles(of: reference) {
      differences.append("roles \(Self.roles(of: storage)) != \(Self.roles(of: reference))")
    }
    return differences
  }

  /// Random edits highlighted incrementally give the same result as highlighting everything,
  /// also if most of the highlighting is deferred and further edits happen before it is done.
  @Test func incrementalHighlightingMatchesFullHighlighting() {
    let failures = Self.withPlainHighlighting { () -> [String] in
      var failures: [String] = []
      for (syncLimit, deferredLimit, completeEvery) in [(8_192, 32_768, 1), (8, 16, 1),
                                                        (8, 16, 5), (0, 4, 3)] {
        var generator = Generator(state: UInt64(syncLimit * 31 + completeEvery))
        let delegate = Self.makeDelegate()
        delegate.synchronousHighlightingLimit = syncLimit
        delegate.deferredHighlightingLimit = deferredLimit
        let storage = NSTextStorage(string: "")
        storage.delegate = delegate
        for step in 1...400 {
          let length = storage.length
          let location = Int.random(in: 0...length, using: &generator)
          let removed = length > location && Int.random(in: 0..<3, using: &generator) == 0
                      ? Int.random(in: 1...min(6, length - location), using: &generator)
                      : 0
          let fragment = Int.random(in: 0..<4, using: &generator) == 0 && removed > 0
                       ? ""
                       : Self.fragments.randomElement(using: &generator)!
          storage.replaceCharacters(in: NSRange(location: location, length: removed),
                                    with: fragment)
          if step % completeEvery == 0 {
            delegate.completeLexicalContext()
            for difference in Self.differencesToHighlightingAtOnce(storage, delegate) {
              failures.append("limits \(syncLimit)/\(deferredLimit), step \(step): " +
                              "\(storage.string.debugDescription): \(difference)")
            }
          }
        }
      }
      return failures
    }
    #expect(failures.isEmpty, "\(failures.prefix(3))")
  }

  /// Opening a string literal re-highlights the following lines; closing it again restores
  /// their highlighting.
  @Test func editsChangingTheLexicalContextOfFollowingLines() {
    let contexts = Self.withPlainHighlighting { () -> [String] in
      let delegate = Self.makeDelegate()
      let storage = NSTextStorage(string: "(a)\n(b)\n(c)")
      storage.delegate = delegate
      delegate.highlight(storage)
      var contexts: [String] = []
      storage.replaceCharacters(in: NSRange(location: 1, length: 0), with: "\"")
      contexts.append(Self.contexts(of: storage))
      storage.replaceCharacters(in: NSRange(location: 9, length: 0), with: "\"")
      contexts.append(Self.contexts(of: storage))
      storage.replaceCharacters(in: NSRange(location: 1, length: 1), with: "")
      contexts.append(Self.contexts(of: storage))
      return contexts
    }
    #expect(contexts == [".sssssssssss", ".ssssssssx...", "........ssss"])
  }

  /// A keystroke that does not change the lexical context at the end of its line only
  /// re-highlights its line.
  @Test func keystrokesOnlyHighlightTheirLine() {
    let failures = Self.withPlainHighlighting { () -> [String] in
      let block = "(define (fact n)\n  (if (zero? n) 1 (* n (fact (- n 1)))))\n" +
                  "(define message \"The factorial\")\n"
      let storage = NSTextStorage(string: String(repeating: block, count: 50))
      let delegate = Self.makeDelegate()
      storage.delegate = delegate
      delegate.highlight(storage)
      var failures: [String] = []
      for location in stride(from: 1000, to: 1400, by: 2) {
        let before = delegate.incrementallyHighlightedCharacters
        storage.replaceCharacters(in: NSRange(location: location, length: 0), with: "x")
        let count = delegate.incrementallyHighlightedCharacters - before
        let line = (storage.string as NSString)
          .lineRange(for: NSRange(location: location, length: 0))
        if count != line.length {
          failures.append("\(location): \(count) instead of \(line.length)")
        }
        storage.replaceCharacters(in: NSRange(location: location, length: 1), with: "")
      }
      failures.append(contentsOf: Self.differencesToHighlightingAtOnce(storage, delegate))
      return failures
    }
    #expect(failures.isEmpty, "\(failures.prefix(3))")
  }

  // MARK: - Parenthesis matching and indentation

  /// Selecting the enclosing expression skips parentheses in multi-line string literals,
  /// symbols, comments and character literals, with and without recorded lexical contexts.
  @Test func selectEnclosingExpressionSkipsLiterals() {
    let code = "(define (f x)\n  (g \")\n(\" #\\) |(|\n   ; )\n   #| ) |# x))"
    let str = code as NSString
    let inner = str.range(of: "(g")
    let cursor = str.range(of: " x))").location + 1
    let expected = NSRange(location: inner.location, length: str.length - 1 - inner.location)
    #expect(TextFormatter.selectEnclosingExpr(string: str,
                                              selectedRange: NSRange(location: cursor, length: 0),
                                              smart: true) == expected)
    let text = NSMutableAttributedString(string: code)
    SchemeSyntaxHighlighter(palette: Self.palette, isDocumented: nil)
      .highlight(text, str, NSRange(location: 0, length: text.length))
    let close = str.length - 2
    #expect(TextFormatter.find(LPAREN, matching: RPAREN, from: close, to: 0, in: str,
                               smart: true, contexts: text) == inner.location)
    #expect(TextFormatter.find(RPAREN, matching: LPAREN, from: inner.location, to: str.length,
                               in: str, smart: true, contexts: text) == close)
    // A parenthesis in a string literal does not match
    let inString = str.range(of: "\")").location + 1
    #expect(TextFormatter.find(LPAREN, matching: RPAREN, from: inString, to: 0, in: str,
                               smart: true, contexts: text) == -1)
  }

  /// Automatic indentation keeps lines that start within a multi-line string literal, and
  /// ignores parentheses in string literals, block comments and character literals.
  @Test func autoIndentKeepsMultiLineStrings() {
    let code = "(define (f)\n(display \"a\n   b (\n c\")\n#| ( |# #\\(\n(g))"
    let result = TextFormatter.autoIndentLines(code as NSString,
                                               range: NSRange(location: 0, length: 0),
                                               tabWidth: 2)
    #expect(result?.0 == "(define (f)\n  (display \"a\n   b (\n c\")\n  #| ( |# #\\(\n  (g))")
  }

  // MARK: - Latency

  /// Measures the latency of highlighting a large program after typical edits. Prints the
  /// times; only fails if highlighting is unreasonably slow. The test yields between its steps,
  /// since other tests on the main actor wait with a deadline.
  @Test func highlightingLatency() async {
    let block = """
      ;; Computes the factorial of `n`
      (define (fact n)
        (if (zero? n) 1 (* n (fact (- n 1)))))
      (define message "The factorial of 10 is")
      (display (string-append message " " (number->string (fact 10)) "\\n"))
      #| A block comment |#
      (define chars (list #\\a #\\( #\\" #\\space))

      """
    func time(_ body: () -> Void) -> Double {
      let start = CFAbsoluteTimeGetCurrent()
      body()
      return (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    }
    let settings = UserSettings.standard
    let highlight = settings.schemeHighlightSyntax
    let markup = settings.schemeMarkupIdent
    settings.schemeHighlightSyntax = true
    settings.schemeMarkupIdent = false
    defer {
      settings.schemeHighlightSyntax = highlight
      settings.schemeMarkupIdent = markup
    }
    let delegate = Self.makeDelegate()
    let storage = NSTextStorage()
    storage.delegate = delegate
    let load = time {
      storage.replaceCharacters(in: NSRange(location: 0, length: 0),
                                with: String(repeating: block, count: 2_000))
    }
    await Task.yield()
    var location = (storage.string as NSString)
      .lineRange(for: NSRange(location: storage.length / 2, length: 0)).location
    var keystroke = 0.0
    for i in 0..<200 {
      keystroke += time {
        storage.replaceCharacters(in: NSRange(location: location + 6, length: 0), with: "x")
      } / 200.0
      location = (storage.string as NSString)
        .lineRange(for: NSRange(location: location, length: 0)).upperBound
      if i % 50 == 0 {
        await Task.yield()
      }
    }
    let open = time {
      storage.replaceCharacters(in: NSRange(location: location, length: 0), with: "\"")
    }
    let openDeferred = time { delegate.completeLexicalContext() }
    await Task.yield()
    let stringToEnd = storage.schemeLexicalContext(before: storage.length)
    let close = time {
      storage.replaceCharacters(in: NSRange(location: location, length: 1), with: "")
    }
    let closeDeferred = time { delegate.completeLexicalContext() }
    print("Highlighting \(storage.length) characters: load \(load) ms, keystroke " +
          "\(keystroke) ms; opening a string \(open) ms + \(openDeferred) ms deferred; " +
          "closing it \(close) ms + \(closeDeferred) ms deferred")
    // The unclosed string literal extends to the end; closing it restores the code after it
    #expect(stringToEnd == .string)
    #expect(storage.schemeLexicalContext(before: storage.length) == .code)
    #expect(keystroke < 10)
    #expect(open < 200)
    #expect(close < 200)
  }

  /// Console input with open parentheses, or that ends in an open string literal, `|...|`
  /// symbol or block comment, is continued on a new line. Like LispKit, block comments do not
  /// nest. Parentheses in literals and comments do not count.
  @Test func consoleInputIsIncomplete() {
    let incomplete = ["(display \"abc", "\"", "(f \"a\\\"b", "\"line 1\nline 2", "|foo bar",
                      "(f |a b", "#| comment", "#| a #| b", "(f 1) #|", "\"a\" \"b", "(define x",
                      "(foo", "(f #\\| 1", "(f #\\\" (g", "#(1 2", "(a (b) \"c\"", "(f \")\"",
                      "(f #\\) 1", "(f ; )\n", "(f |)|", "(f #| ) |#", "(f)\n(g"]
    let complete = ["", "(display \"abc\")", "\"a\\\"b\"", "|foo|", "#| a |#", "#| a #| b |# c",
                    "; \"comment", "#\\\"", "#\\(", "(f #\\( 1)", "(f \"(\") ; (", "|(|",
                    "#| ( |#", "(car '(1 2))", "x", "x)", "(a)) (", "(f)\n(g)"]
    for input in incomplete {
      #expect(TextFormatter.isIncomplete(input), "\(input)")
    }
    for input in complete {
      #expect(!TextFormatter.isIncomplete(input), "\(input)")
    }
  }

  /// Commands in the console keep their syntax highlighting as colors only, so that the font of
  /// the console applies to them
  @Test func highlightedCommands() throws {
    let palette = SchemeSyntaxPalette(text: .black, parens: .red, literals: .green,
                                      comments: .gray, docuIdent: .blue)
    let highlighter = SchemeSyntaxHighlighter(palette: palette, isDocumented: { $0 == "car" })
    let command = ConsoleOutput.command("(car \"x\") ; c", highlighter: highlighter)
    let text = try #require(command.displayText)
    func color(of part: String) -> Color? {
      guard let range = text.range(of: part) else {
        return nil
      }
      return text[range].runs.first?.foregroundColor
    }
    #expect(String(text.characters) == "(car \"x\") ; c")
    #expect(color(of: "(") == Color(uiColor: .red))
    #expect(color(of: "car") == Color(uiColor: .blue))
    #expect(color(of: "\"x\"") == Color(uiColor: .green))
    #expect(color(of: "; c") == Color(uiColor: .gray))
    #expect(text.runs.allSatisfy { $0.font == nil && $0.uiKit.font == nil })
    // Without highlighter, commands are plain text
    let plain = ConsoleOutput.command("(car x)")
    #expect(plain.kind == .command(nil))
    #expect(plain.displayText == nil)
    #expect(ConsoleOutput.output("x").displayText == nil)
  }
}
