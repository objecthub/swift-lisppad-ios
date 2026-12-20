//
//  SchemeDefinitionScanner.swift
//  LispPad
//
//  Created by Matthias Zenger on 20/12/2026.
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

import Foundation

///
/// A name defined at the top level of a Scheme program, e.g. by `define`.
///
struct SchemeDefinition: Equatable {

  /// The defined name
  let name: String

  /// What the name stands for
  let kind: CompletionKind

  /// The signature of a procedure or a syntax, e.g. `(square x)`, if it is known
  let signature: String?

  /// The documentation string of a procedure, e.g. `"Returns x * x"` in
  /// `(define (square x) "Returns x * x" (* x x))`
  var documentation: String? = nil

  /// The range of the name in the text (UTF-16)
  let range: NSRange
}

///
/// Finds the names that a Scheme program defines at the top level: with `define`,
/// `define-values`, `define-syntax`, `define-record-type` and other forms whose name starts
/// with `define`. Definitions within `begin`, `define-library` and the clauses of `cond-expand`
/// count as top-level definitions, definitions within other forms (e.g. the body of a procedure)
/// do not.
///
/// The scanner reads the UTF-16 characters of the text once. It skips strings, `|symbols|`,
/// comments (`;`, `#|...|#` and `#;`), character literals and quoted data, and it only builds a
/// syntax tree for the few data that make up the heads of definitions; the bodies of definitions
/// and all other top-level forms are skipped without building anything.
///
struct SchemeDefinitionScanner {

  /// Returns the top-level definitions of the Scheme program `text`, in the order in which they
  /// appear in the text.
  static func definitions(in text: NSString) -> [SchemeDefinition] {
    let length = text.length
    guard length > 0 else {
      return []
    }
    var chars = [unichar](repeating: 0, count: length)
    text.getCharacters(&chars, range: NSRange(location: 0, length: length))
    return chars.withUnsafeBufferPointer { buffer in
      var scanner = SchemeDefinitionScanner(chars: buffer)
      scanner.scanForms(inList: false, clauses: false)
      return scanner.found
    }
  }

  /// The longest signature; longer signatures are cut off
  private static let maxSignatureLength = 100

  /// The maximum number of nodes of a datum read as a tree. Larger data are skipped.
  private static let maxDatumNodes = 2000

  private let chars: UnsafeBufferPointer<unichar>
  private var pos: Int = 0
  private var found: [SchemeDefinition] = []

  private init(chars: UnsafeBufferPointer<unichar>) {
    self.chars = chars
  }

  // MARK: - Tokens

  /// The tokens of the scanner. Ranges are ranges of UTF-16 characters.
  private enum Token {
    /// End of text
    case eof
    /// `(`, `[` or `{` starting a form
    case open(Int)
    /// `#(` or another opening parenthesis of data, e.g. of a vector
    case openData(Int)
    /// `)`, `]` or `}`
    case close
    /// A quote, quasiquote, unquote or another prefix of a datum that is not code
    case prefix
    /// A symbol or a number
    case symbol(Range<Int>)
    /// A string, a character or another atom that is not a symbol
    case atom(Range<Int>)
  }

  private static let LPAREN: unichar = 0x28     // (
  private static let RPAREN: unichar = 0x29     // )
  private static let LBRACKET: unichar = 0x5B   // [
  private static let RBRACKET: unichar = 0x5D   // ]
  private static let LBRACE: unichar = 0x7B     // {
  private static let RBRACE: unichar = 0x7D     // }
  private static let DQUOTE: unichar = 0x22     // "
  private static let SEMI: unichar = 0x3B       // ;
  private static let BAR: unichar = 0x7C        // |
  private static let HASH: unichar = 0x23       // #
  private static let BACKSLASH: unichar = 0x5C  // \
  private static let QUOTE: unichar = 0x27      // '
  private static let BACKQUOTE: unichar = 0x60  // `
  private static let COMMA: unichar = 0x2C      // ,
  private static let AT: unichar = 0x40         // @
  private static let NEWLINE: unichar = 0x0A    // \n
  private static let CR: unichar = 0x0D         // \r

  @inline(__always)
  private static func isWhitespace(_ ch: unichar) -> Bool {
    if ch <= 0x20 {
      return true
    } else if ch < 0x85 {
      return false
    }
    return ch == 0x85 || ch == 0xA0 || ch == 0x1680 || (ch >= 0x2000 && ch <= 0x200A) ||
           ch == 0x2028 || ch == 0x2029 || ch == 0x202F || ch == 0x205F || ch == 0x3000
  }

  @inline(__always)
  private static func isDelimiter(_ ch: unichar) -> Bool {
    switch ch {
      case LPAREN, RPAREN, LBRACKET, RBRACKET, LBRACE, RBRACE, DQUOTE, SEMI, BAR:
        return true
      default:
        return isWhitespace(ch)
    }
  }

  /// Skips white space and comments.
  private mutating func skipAtmosphere() {
    let end = self.chars.count
    while self.pos < end {
      let ch = self.chars[self.pos]
      if Self.isWhitespace(ch) {
        self.pos += 1
      } else if ch == Self.SEMI {
        while self.pos < end && self.chars[self.pos] != Self.NEWLINE &&
              self.chars[self.pos] != Self.CR {
          self.pos += 1
        }
      } else if ch == Self.HASH && self.pos + 1 < end && self.chars[self.pos + 1] == Self.BAR {
        self.skipBlockComment()
      } else if ch == Self.HASH && self.pos + 1 < end && self.chars[self.pos + 1] == Self.SEMI {
        self.pos += 2
        self.skipDatum()
      } else {
        return
      }
    }
  }

  /// Skips a block comment `#|...|#`, which may be nested.
  private mutating func skipBlockComment() {
    let end = self.chars.count
    var depth = 0
    while self.pos < end {
      let ch = self.chars[self.pos]
      if ch == Self.HASH && self.pos + 1 < end && self.chars[self.pos + 1] == Self.BAR {
        depth += 1
        self.pos += 2
      } else if ch == Self.BAR && self.pos + 1 < end && self.chars[self.pos + 1] == Self.HASH {
        depth -= 1
        self.pos += 2
        if depth == 0 {
          return
        }
      } else {
        self.pos += 1
      }
    }
  }

  /// Skips text up to and including the next unescaped `terminator`.
  private mutating func skipDelimited(by terminator: unichar) {
    let end = self.chars.count
    while self.pos < end {
      let ch = self.chars[self.pos]
      self.pos += 1
      if ch == Self.BACKSLASH {
        self.pos += 1
      } else if ch == terminator {
        return
      }
    }
    self.pos = end
  }

  /// Skips characters that are not delimiters.
  private mutating func skipAtom() {
    let end = self.chars.count
    while self.pos < end && !Self.isDelimiter(self.chars[self.pos]) {
      self.pos += 1
    }
  }

  /// Reads the next token.
  private mutating func nextToken() -> Token {
    self.skipAtmosphere()
    let end = self.chars.count
    guard self.pos < end else {
      return .eof
    }
    let start = self.pos
    let ch = self.chars[start]
    switch ch {
      case Self.LPAREN, Self.LBRACKET, Self.LBRACE:
        self.pos += 1
        return .open(start)
      case Self.RPAREN, Self.RBRACKET, Self.RBRACE:
        self.pos += 1
        return .close
      case Self.DQUOTE:
        self.pos += 1
        self.skipDelimited(by: Self.DQUOTE)
        return .atom(start..<self.pos)
      case Self.BAR:
        self.pos += 1
        self.skipDelimited(by: Self.BAR)
        return .symbol(start..<self.pos)
      case Self.QUOTE, Self.BACKQUOTE:
        self.pos += 1
        return .prefix
      case Self.COMMA:
        self.pos += 1
        if self.pos < end && self.chars[self.pos] == Self.AT {
          self.pos += 1
        }
        return .prefix
      case Self.HASH:
        guard start + 1 < end else {
          self.pos += 1
          return .atom(start..<self.pos)
        }
        let next = self.chars[start + 1]
        switch next {
          case Self.LPAREN, Self.LBRACKET:
            // A vector
            self.pos += 2
            return .openData(start)
          case Self.QUOTE, Self.BACKQUOTE, Self.COMMA:
            // Syntax quotes
            self.pos += 2
            if next == Self.COMMA && self.pos < end && self.chars[self.pos] == Self.AT {
              self.pos += 1
            }
            return .prefix
          case Self.BACKSLASH:
            // A character literal: the character after `#\` can be a delimiter, e.g. in `#\(`
            self.pos += 3
            self.skipAtom()
            self.pos = min(self.pos, end)
            return .atom(start..<self.pos)
          default:
            // Booleans, numbers, `#!optional`, and prefixes of bytevectors like `#u8(`
            self.pos += 1
            self.skipAtom()
            if self.pos < end && (self.chars[self.pos] == Self.LPAREN ||
                                  self.chars[self.pos] == Self.LBRACKET) {
              return .prefix
            }
            return .atom(start..<self.pos)
        }
      default:
        self.pos += 1
        self.skipAtom()
        return .symbol(start..<self.pos)
    }
  }

  /// Skips the rest of a list up to and including its closing parenthesis.
  private mutating func skipToClose() {
    var depth = 1
    while true {
      switch self.nextToken() {
        case .eof:
          return
        case .open(_), .openData(_):
          depth += 1
        case .close:
          depth -= 1
          if depth == 0 {
            return
          }
        default:
          break
      }
    }
  }

  /// Skips the next datum. A closing parenthesis is not consumed.
  private mutating func skipDatum() {
    let start = self.pos
    switch self.nextToken() {
      case .open(_), .openData(_):
        self.skipToClose()
      case .prefix:
        self.skipDatum()
      case .close:
        self.pos = start
      default:
        break
    }
  }

  // MARK: - Data

  /// The data that are read for the heads of definitions
  private indirect enum Datum {
    case symbol(String, NSRange)
    case list([Datum], NSRange)
    case other(NSRange)

    var range: NSRange {
      switch self {
        case .symbol(_, let range), .list(_, let range), .other(let range):
          return range
      }
    }

    /// The symbol, if this is a symbol other than `.`
    var symbol: (name: String, range: NSRange)? {
      if case .symbol(let name, let range) = self, name != "." {
        return (name, range)
      }
      return nil
    }

    /// The symbol at the head of nested lists, e.g. `f` for `((f a) b)`
    var headSymbol: (name: String, range: NSRange)? {
      var datum = self
      while case .list(let elements, _) = datum, let first = elements.first {
        datum = first
      }
      return datum.symbol
    }
  }

  private func string(_ range: Range<Int>) -> String {
    return String(decoding: UnsafeBufferPointer(rebasing: self.chars[range]), as: UTF16.self)
  }

  /// Reads the next datum as a tree. Returns `nil` at the end of the text and at a closing
  /// parenthesis, which is consumed.
  private mutating func readDatum() -> Datum? {
    var budget = Self.maxDatumNodes
    return self.readDatum(budget: &budget)
  }

  private mutating func readDatum(budget: inout Int) -> Datum? {
    let start = self.pos
    switch self.nextToken() {
      case .eof, .close:
        return nil
      case .symbol(let range):
        return .symbol(self.string(range), NSRange(range))
      case .atom(let range):
        return .other(NSRange(range))
      case .prefix:
        self.skipDatum()
        return .other(NSRange(location: start, length: self.pos - start))
      case .openData(let open):
        self.skipToClose()
        return .other(NSRange(location: open, length: self.pos - open))
      case .open(let open):
        var elements: [Datum] = []
        while let element = self.readDatum(budget: &budget) {
          elements.append(element)
          budget -= 1
          if budget <= 0 {
            self.skipToClose()
            return .other(NSRange(location: open, length: self.pos - open))
          }
        }
        return .list(elements, NSRange(location: open, length: self.pos - open))
    }
  }

  /// The text of `range` as a signature: white space is reduced to a single space, and there is
  /// no space after an opening and before a closing parenthesis. Long signatures are cut off.
  private func signature(_ range: NSRange) -> String {
    var units: [unichar] = []
    units.reserveCapacity(min(range.length, Self.maxSignatureLength + 1))
    var space = false
    var i = range.location
    let end = min(range.location + range.length, self.chars.count)
    while i < end && units.count <= Self.maxSignatureLength {
      let ch = self.chars[i]
      i += 1
      if Self.isWhitespace(ch) {
        space = true
        continue
      }
      if space && !units.isEmpty && ch != Self.RPAREN && ch != Self.RBRACKET &&
         units.last != Self.LPAREN && units.last != Self.LBRACKET {
        units.append(0x20)
      }
      space = false
      units.append(ch)
    }
    if i < end {
      return String(decoding: units.prefix(Self.maxSignatureLength), as: UTF16.self) + "…"
    }
    return String(decoding: units, as: UTF16.self)
  }

  /// The text of the elements of `list` in a signature, e.g. `a b . c` for `(a b . c)`
  private func parameters(_ list: Datum) -> String? {
    switch list {
      case .list(let elements, _):
        guard let first = elements.first, let last = elements.last else {
          return ""
        }
        let text = self.signature(NSRange(location: first.range.location,
                                          length: last.range.location + last.range.length -
                                                  first.range.location))
        return text
      case .symbol(let name, _):
        return ". " + name
      default:
        return nil
    }
  }

  private mutating func define(_ symbol: (name: String, range: NSRange)?,
                               _ kind: CompletionKind,
                               _ signature: String? = nil,
                               documentation: String? = nil) {
    if let symbol = symbol {
      self.found.append(SchemeDefinition(name: symbol.name, kind: kind,
                                         signature: signature,
                                         documentation: documentation,
                                         range: symbol.range))
    }
  }

  /// Reads a documentation string at the beginning of a body: a string literal followed by
  /// another expression. If there is none, nothing is read.
  private mutating func readDocumentationString() -> String? {
    let start = self.pos
    if case .atom(let range) = self.nextToken(), self.chars[range.lowerBound] == Self.DQUOTE {
      self.skipAtmosphere()
      if self.pos < self.chars.count && !Self.isClosing(self.chars[self.pos]) {
        return self.stringLiteral(range)
      }
    }
    self.pos = start
    return nil
  }

  @inline(__always)
  private static func isClosing(_ ch: unichar) -> Bool {
    return ch == RPAREN || ch == RBRACKET || ch == RBRACE
  }

  /// The content of the string literal in `range` with escapes resolved, normalized by
  /// `Docstring.normalized`.
  private func stringLiteral(_ range: Range<Int>) -> String? {
    var units: [unichar] = []
    var i = range.lowerBound + 1
    let end = range.upperBound - 1
    while i < end {
      var ch = self.chars[i]
      if ch == Self.BACKSLASH && i + 1 < end {
        i += 1
        switch self.chars[i] {
          case 0x6E:  // n
            ch = Self.NEWLINE
          case 0x74:  // t
            ch = 0x09
          default:
            ch = self.chars[i]
        }
      }
      units.append(ch)
      i += 1
    }
    return Docstring.normalized(String(decoding: units, as: UTF16.self))
  }

  // MARK: - Forms

  /// Scans top-level forms. If `inList` is true, the forms are elements of a list and the
  /// scan ends after the closing parenthesis of the list. If `clauses` is true, the forms are
  /// clauses of `cond-expand`.
  private mutating func scanForms(inList: Bool, clauses: Bool) {
    while true {
      switch self.nextToken() {
        case .eof:
          return
        case .close:
          if inList {
            return
          }
        case .prefix:
          self.skipDatum()
        case .openData(_):
          self.skipToClose()
        case .open(_):
          if clauses {
            // A clause of `cond-expand`: a feature requirement followed by top-level forms
            self.skipDatum()
            self.scanForms(inList: true, clauses: false)
          } else {
            self.scanForm()
          }
        default:
          break
      }
    }
  }

  /// Scans a top-level form after its opening parenthesis.
  private mutating func scanForm() {
    let start = self.pos
    guard case .symbol(let range) = self.nextToken() else {
      self.pos = start
      self.skipToClose()
      return
    }
    // Only symbols starting with `b`, `c`, `d` or `m` can be heads that matter
    switch self.chars[range.lowerBound] {
      case 0x62, 0x63, 0x64, 0x6D:
        break
      default:
        self.skipToClose()
        return
    }
    let head = self.string(range)
    switch head {
      case "begin", "define-library", "module":
        self.scanForms(inList: true, clauses: false)
      case "cond-expand":
        self.scanForms(inList: true, clauses: true)
      case "define":
        self.scanDefine()
      case "define-values":
        self.scanDefineValues()
      case "define-record-type":
        self.scanDefineRecordType()
      default:
        if head.hasPrefix("define") {
          self.scanOtherDefinition(head)
        } else {
          self.skipToClose()
        }
    }
  }

  /// Scans `(define name expr)`, `(define (name . params) body ...)` and curried definitions
  /// like `(define ((name a) b) body ...)`, after `define`.
  private mutating func scanDefine() {
    guard let target = self.readDatum() else {
      return
    }
    switch target {
      case .list(_, let range):
        let signature = self.signature(range)
        self.define(target.headSymbol, .procedure, signature,
                    documentation: self.readDocumentationString())
      case .symbol(let name, _):
        // A procedure if the value is a `lambda` expression
        let start = self.pos
        if case .open(_) = self.nextToken(), case .symbol(let range) = self.nextToken() {
          let head = self.string(range)
          if head == "lambda" || head == "λ" {
            if let params = self.readDatum() {
              let signature = self.parameters(params).map { text in
                text.isEmpty ? "(\(name))" : "(\(name) \(text))"
              }
              self.define(target.symbol, .procedure, signature,
                          documentation: self.readDocumentationString())
              self.skipToClose()
            } else {
              // `(lambda)` ended already
              self.define(target.symbol, .procedure)
            }
          } else {
            self.define(target.symbol, head.hasSuffix("lambda") ? .procedure : .variable)
            self.skipToClose()
          }
        } else {
          self.pos = start
          self.define(target.symbol, .variable)
        }
      default:
        break
    }
    self.skipToClose()
  }

  /// Scans `(define-values formals expr)` after `define-values`.
  private mutating func scanDefineValues() {
    guard let formals = self.readDatum() else {
      return
    }
    switch formals {
      case .list(let elements, _):
        for element in elements {
          self.define(element.symbol, .variable)
        }
      default:
        self.define(formals.symbol, .variable)
    }
    self.skipToClose()
  }

  /// Scans `(define-record-type type (constructor field ...) predicate (field accessor modifier)
  /// ...)` after `define-record-type`. The type may also be a list starting with the type, the
  /// constructor a name or `#f`.
  private mutating func scanDefineRecordType() {
    guard let type = self.readDatum() else {
      return
    }
    let typeName = type.headSymbol
    self.define(typeName, .type)
    var record = typeName?.name ?? "record"
    if record.hasPrefix("<") && record.hasSuffix(">") && record.count > 2 {
      record = String(record.dropFirst().dropLast())
    }
    guard let constructor = self.readDatum() else {
      return
    }
    if case .list(_, let range) = constructor {
      self.define(constructor.headSymbol, .constructor, self.signature(range))
    } else {
      self.define(constructor.symbol, .constructor)
    }
    guard let predicate = self.readDatum() else {
      return
    }
    if let symbol = predicate.symbol {
      self.define(symbol, .procedure, "(\(symbol.name) obj)")
    }
    while let field = self.readDatum() {
      guard case .list(let elements, _) = field else {
        continue
      }
      if elements.count > 1, let accessor = elements[1].symbol {
        self.define(accessor, .procedure, "(\(accessor.name) \(record))")
      }
      if elements.count > 2, let modifier = elements[2].symbol {
        self.define(modifier, .procedure, "(\(modifier.name) \(record) value)")
      }
    }
  }

  /// Scans a definition with a form `head` other than `define`, `define-values` and
  /// `define-record-type`, e.g. `define-syntax`, after `head`. The first argument is the
  /// defined name, or a list whose head is the defined name.
  private mutating func scanOtherDefinition(_ head: String) {
    guard let target = self.readDatum() else {
      return
    }
    let kind: CompletionKind
    if head.contains("syntax") || head.contains("macro") {
      kind = .syntax
    } else if head.contains("type") || head.contains("class") || head.contains("record") ||
              head.contains("struct") {
      kind = .type
    } else if case .list(_, _) = target {
      kind = .procedure
    } else if head.contains("generic") || head.contains("method") ||
              head.contains("procedure") || head.contains("function") {
      kind = .procedure
    } else {
      kind = .variable
    }
    if case .list(_, let range) = target {
      self.define(target.headSymbol, kind, self.signature(range))
    } else {
      self.define(target.symbol, kind)
    }
    self.skipToClose()
  }
}
