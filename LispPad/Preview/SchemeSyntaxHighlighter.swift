//
//  SchemeSyntaxHighlighter.swift
//  LispPad
//
//  Shared between the LispPad app and the "LispPad QuickLook" extension.
//
//  Copyright © 2026 Matthias Zenger. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import UIKit

/// The colors used for highlighting Scheme code.
struct SchemeSyntaxPalette {
  let text: UIColor
  let parens: UIColor
  let literals: UIColor
  let comments: UIColor
  let docuIdent: UIColor
}

/// The lexical context of a character of Scheme code. `SchemeSyntaxHighlighter` stores it in
/// the `schemeLexicalContext` attribute of every character that is not plain code, so that the
/// editor can resume highlighting at any line, and so that parenthesis matching can skip
/// string literals, symbols, comments and character literals without lexing the code again.
enum SchemeLexicalContext: Int {
  /// Plain code. Characters in this context do not have the attribute.
  case code = 0
  /// A string literal, from its opening `"` up to, but excluding, its closing `"`.
  case string = 1
  /// A `|...|` symbol, from its opening bar up to, but excluding, its closing bar.
  case symbol = 2
  /// A `#|...|#` block comment, from its `#|` up to, but excluding, its final `#`.
  case blockComment = 3
  /// A `;` comment up to, but excluding, the line end.
  case lineComment = 4
  /// A character literal such as `#\a`, `#\(` or `#\space`.
  case character = 5
  /// The closing delimiter of a string literal, a `|...|` symbol or a block comment.
  case closing = 6

  /// The context of the position right after a character in this context. String literals,
  /// symbols and comments continue; after all other characters, code follows.
  var continuation: SchemeLexicalContext {
    switch self {
      case .string, .symbol, .blockComment, .lineComment:
        return self
      case .code, .character, .closing:
        return .code
    }
  }

  /// Can a token in this context span several lines?
  var isMultiLine: Bool {
    return self == .string || self == .symbol || self == .blockComment
  }
}

extension NSAttributedString.Key {
  /// The lexical context of a character of Scheme code; see `SchemeLexicalContext`. The value
  /// is the raw value of the context. Characters of plain code do not have this attribute.
  static let schemeLexicalContext = NSAttributedString.Key("net.objecthub.LispPad.lexicalContext")
}

extension NSAttributedString {

  /// The lexical context of the character at `index`, as the highlighter recorded it.
  func schemeLexicalContext(at index: Int,
                            effectiveRange: NSRangePointer? = nil) -> SchemeLexicalContext {
    guard let value = self.attribute(.schemeLexicalContext,
                                     at: index,
                                     effectiveRange: effectiveRange) as? Int else {
      return .code
    }
    return SchemeLexicalContext(rawValue: value) ?? .code
  }

  /// The lexical context of the position `index`, i.e. between the characters at `index - 1`
  /// and `index`. At the start of a line, this is `.code` unless the line starts within a
  /// string literal, a symbol or a block comment.
  func schemeLexicalContext(before index: Int) -> SchemeLexicalContext {
    guard index > 0 && index <= self.length else {
      return .code
    }
    return self.schemeLexicalContext(at: index - 1).continuation
  }
}

/// Colors Scheme code by setting the `foregroundColor` attribute, and records the lexical
/// context of every character in the `schemeLexicalContext` attribute. The code editor and the
/// Quick Look extension both use it, so that they highlight code in the same way.
struct SchemeSyntaxHighlighter {
  private static let initialIdentCharacters = CharacterSet(charactersIn: "!$%&*/:<=>?^_~@")
  private static let subsequentIdentCharacters = CharacterSet(charactersIn: "+-.")
  private static let digitCharacters = CharacterSet(charactersIn: "0123456789")
  private static let carriageReturn: unichar = 13

  /// The colors to use.
  let palette: SchemeSyntaxPalette

  /// Determines which identifiers get the color for documented identifiers. Identifiers are not
  /// marked up at all if this is `nil`.
  let isDocumented: ((String) -> Bool)?

  /// Highlights the characters of `range` in `text`, which is the attributed version of `str`.
  /// Characters that are not highlighted otherwise get the text color. `context` is the lexical
  /// context in which `range` starts; it is not `.code` if `range` starts within a multi-line
  /// string literal, symbol or block comment, which
  /// `NSAttributedString.schemeLexicalContext(before:)` tells for text that was highlighted
  /// before. Returns the lexical context at the end of `range`, in the same form.
  @discardableResult
  func highlight(_ text: NSMutableAttributedString,
                 _ str: NSString,
                 _ range: NSRange,
                 in context: SchemeLexicalContext = .code) -> SchemeLexicalContext {
    var i = range.location
    let end = range.location + range.length
    var context = context.continuation
    // Start of the current string literal, symbol or comment
    var tokenStart = i
    // Did the current symbol start with a bar within `range`?
    var tokenOpened = false
    // In string literals and symbols: is the previous character an unescaped `\`?
    // In block comments: is the previous character a `|`?
    var escaped = false
    var numberStart = Int.min
    var symbolStart = Int.min
    // All characters get their attributes in order, exactly once
    var out = AttributeWriter(text: text, location: i, textColor: self.palette.text)
    while i < end {
      let ch = str.character(at: i)
      switch context {
        case .string, .symbol:
          if escaped {
            escaped = false
          } else if ch == BACKSLASH {
            escaped = true
          } else if ch == (context == .string ? DQUOTE : BAR) {
            self.write(context, &out, tokenStart, tokenOpened, i)
            out.write(i, i + 1, self.color(for: context) ?? self.palette.parens, .closing)
            context = .code
          }
          i += 1
          continue
        case .blockComment:
          if escaped && ch == HASH {
            self.write(context, &out, tokenStart, tokenOpened, i)
            out.write(i, i + 1, self.palette.comments, .closing)
            context = .code
          } else {
            escaped = ch == BAR
          }
          i += 1
          continue
        case .lineComment:
          if ch == NEWLINE || ch == Self.carriageReturn {
            self.write(context, &out, tokenStart, tokenOpened, i)
            context = .code
          }
          i += 1
          continue
        case .code, .character, .closing:
          break
      }
      if symbolStart < 0 {
        switch ch {
          case D0, D1, D2, D3, D4, D5, D6, D7, D8, D9:
            if numberStart < 0 {
              numberStart = i
            }
            i += 1
            continue
          default:
            if numberStart >= 0 {
              out.write(numberStart, i, self.palette.literals, .code)
              numberStart = .min
            }
        }
      }
      switch ch {
        case DQUOTE:
          self.markupIdentifier(&out, str, &symbolStart, i)
          tokenStart = i
          tokenOpened = true
          context = .string
          escaped = false
        case SEMI:
          self.markupIdentifier(&out, str, &symbolStart, i)
          tokenStart = i
          tokenOpened = true
          context = .lineComment
        case BAR:
          self.markupIdentifier(&out, str, &symbolStart, i)
          tokenStart = i
          tokenOpened = true
          context = .symbol
          escaped = false
        case HASH:
          self.markupIdentifier(&out, str, &symbolStart, i)
          let next = i + 1 < end ? str.character(at: i + 1) : 0
          if next == BAR {
            tokenStart = i
            tokenOpened = true
            context = .blockComment
            escaped = false
            i += 2
            continue
          } else if next == BACKSLASH {
            // A character literal; its character is never a delimiter, and a character name
            // such as `space` is not an identifier
            var j = i + 2
            if j < end {
              let c = str.character(at: j)
              j += 1
              if let sc = UnicodeScalar(c), CharacterSet.letters.contains(sc) {
                while j < end,
                      let sc = UnicodeScalar(str.character(at: j)),
                      CharacterSet.letters.contains(sc) || Self.digitCharacters.contains(sc) {
                  j += 1
                }
              }
            }
            out.write(i, i + 2, self.palette.parens, .character)
            out.write(i + 2, j, self.palette.text, .character)
            i = j
            continue
          }
          out.write(i, i + 1, self.palette.parens, .code)
        case LPAREN, RPAREN, LBRACE, RBRACE, LBRACKET, RBRACKET, QUOTE, BQUOTE, COMMA,
             BACKSLASH:
          self.markupIdentifier(&out, str, &symbolStart, i)
          out.write(i, i + 1, self.palette.parens, .code)
        case NEWLINE:
          self.markupIdentifier(&out, str, &symbolStart, i)
        default:
          if symbolStart >= 0 {
            if let sc = UnicodeScalar(ch),
               !CharacterSet.letters.contains(sc),
               !Self.initialIdentCharacters.contains(sc),
               !Self.subsequentIdentCharacters.contains(sc),
               !Self.digitCharacters.contains(sc) {
              self.markupIdentifier(&out, str, &symbolStart, i)
            }
          } else if self.isDocumented != nil,
                    let sc = UnicodeScalar(ch),
                    CharacterSet.letters.contains(sc) || Self.initialIdentCharacters.contains(sc) {
            symbolStart = i
          }
      }
      i += 1
    }
    switch context {
      case .string, .symbol, .blockComment, .lineComment:
        self.write(context, &out, tokenStart, tokenOpened, end)
      case .code, .character, .closing:
        if numberStart >= 0 {
          out.write(numberStart, end, self.palette.literals, .code)
        } else {
          self.markupIdentifier(&out, str, &symbolStart, end)
        }
    }
    out.finish(end)
    return context
  }

  /// The color of a token in lexical context `context`, if it has one.
  private func color(for context: SchemeLexicalContext) -> UIColor? {
    switch context {
      case .string:
        return self.palette.literals
      case .blockComment, .lineComment:
        return self.palette.comments
      default:
        return nil
    }
  }

  /// Writes the attributes of the string literal, symbol or comment `context` from `start` up
  /// to `end`, excluding its closing delimiter. `opened` tells whether `start` is the opening
  /// delimiter of a symbol.
  private func write(_ context: SchemeLexicalContext,
                     _ out: inout AttributeWriter,
                     _ start: Int,
                     _ opened: Bool,
                     _ end: Int) {
    if let color = self.color(for: context) {
      out.write(start, end, color, context)
    } else if opened && start < end {
      out.write(start, start + 1, self.palette.parens, context)
      out.write(start + 1, end, self.palette.text, context)
    } else {
      out.write(start, end, self.palette.text, context)
    }
  }

  /// If an identifier starts at `start`, gives the identifier in `str` up to `end` the color
  /// for documented identifiers if it is documented. Resets `start`.
  private func markupIdentifier(_ out: inout AttributeWriter,
                                _ str: NSString,
                                _ start: inout Int,
                                _ end: Int) {
    guard start >= 0 else {
      return
    }
    if let isDocumented = self.isDocumented,
       isDocumented(str.substring(with: NSRange(location: start, length: end - start))) {
      out.write(start, end, self.palette.docuIdent, .code)
    }
    start = .min
  }

  /// Sets the color and the lexical context of consecutive characters of an attributed string,
  /// merging adjacent ranges with the same attributes. Text with many attribute runs stores
  /// them in an array, so attribute changes that add or remove runs are expensive; this keeps
  /// the runs of code that was highlighted before as they are.
  private struct AttributeWriter {
    let text: NSMutableAttributedString
    let textColor: UIColor
    /// The location up to which the attributes are written or pending
    private var location: Int
    /// The pending range with the same attributes
    private var start: Int
    private var color: UIColor
    private var context: SchemeLexicalContext

    init(text: NSMutableAttributedString, location: Int, textColor: UIColor) {
      self.text = text
      self.textColor = textColor
      self.location = location
      self.start = location
      self.color = textColor
      self.context = .code
    }

    /// Gives the characters from `start` to `end` color `color` and lexical context `context`;
    /// the characters before `start` that do not have attributes yet get the text color.
    mutating func write(_ start: Int,
                        _ end: Int,
                        _ color: UIColor,
                        _ context: SchemeLexicalContext) {
      guard start < end else {
        return
      }
      assert(start >= self.location, "attributes written out of order")
      if start > self.location {
        self.extend(to: start, self.textColor, .code)
      }
      self.extend(to: end, color, context)
    }

    /// Gives all remaining characters up to `end` the text color.
    mutating func finish(_ end: Int) {
      if end > self.location {
        self.extend(to: end, self.textColor, .code)
      }
      self.flush()
    }

    private mutating func extend(to end: Int,
                                 _ color: UIColor,
                                 _ context: SchemeLexicalContext) {
      if color !== self.color || context != self.context {
        self.flush()
        self.start = self.location
        self.color = color
        self.context = context
      }
      self.location = end
    }

    private func flush() {
      guard self.start < self.location else {
        return
      }
      let range = NSRange(location: self.start, length: self.location - self.start)
      // Keep the attributes if they are the same already, e.g. for code that was highlighted
      // before
      var colorRange = NSRange(location: 0, length: 0)
      var contextRange = NSRange(location: 0, length: 0)
      if let color = self.text.attribute(.foregroundColor,
                                         at: range.location,
                                         longestEffectiveRange: &colorRange,
                                         in: range) as? UIColor,
         colorRange == range,
         color == self.color,
         (self.text.attribute(.schemeLexicalContext,
                              at: range.location,
                              longestEffectiveRange: &contextRange,
                              in: range) as? Int) == (self.context == .code ? nil
                                                                            : self.context.rawValue),
         contextRange == range {
        return
      }
      var run = NSRange(location: 0, length: 0)
      _ = self.text.attributes(at: range.location, effectiveRange: &run)
      if run.location + run.length < range.location + range.length,
         var attributes = Self.uniformAttributes(of: self.text, in: range) {
        // Adding attributes works run by run, which is slow if runs merge; set the attributes
        // of a range covering several runs at once instead
        attributes[.foregroundColor] = self.color
        if self.context != .code {
          attributes[.schemeLexicalContext] = self.context.rawValue
        }
        self.text.setAttributes(attributes, range: range)
      } else if self.context == .code {
        self.text.addAttribute(.foregroundColor, value: self.color, range: range)
        self.text.removeAttribute(.schemeLexicalContext, range: range)
      } else {
        self.text.addAttributes([.foregroundColor: self.color,
                                 .schemeLexicalContext: self.context.rawValue],
                                range: range)
      }
    }

    /// The attributes that all characters of `range` share, apart from the attributes that
    /// the highlighter sets, or `nil` if they differ.
    private static func uniformAttributes(
        of text: NSAttributedString,
        in range: NSRange) -> [NSAttributedString.Key: Any]? {
      var uniform: NSDictionary? = nil
      var isUniform = true
      text.enumerateAttributes(in: range, options: [.longestEffectiveRangeNotRequired]) {
        (attributes, _, stop) in
        var attributes = attributes
        attributes[.foregroundColor] = nil
        attributes[.schemeLexicalContext] = nil
        if let uniform {
          if !uniform.isEqual(to: attributes) {
            isUniform = false
            stop.pointee = true
          }
        } else {
          uniform = attributes as NSDictionary
        }
      }
      return isUniform ? uniform as? [NSAttributedString.Key: Any] : nil
    }
  }
}
