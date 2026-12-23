//
//  TextFormatter.swift
//  LispPad
//
//  Created by Matthias Zenger on 29/04/2021.
//  Copyright © 2021 Matthias Zenger. All rights reserved.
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
import UIKit

struct TextFormatter {

  private static let (nested, fixed) = { () -> (Set<String>, Set<String>) in
    var nested = Set<String>()
    var fixed = Set<String>()
    if let url = Bundle.main.url(forResource: "IndentationRules", withExtension: "plist"),
       let indentationConfig = NSDictionary(contentsOf: url),
       let nestedIndent = indentationConfig.value(forKey: "nested indentation") as? [Any],
       let fixedIndent = indentationConfig.value(forKey: "fixed indentation") as? [Any] {
      for str in nestedIndent {
        if let ident = str as? String {
          nested.insert(ident)
        }
      }
      for str in fixedIndent {
        if let ident = str as? String {
          fixed.insert(ident)
        }
      }
    }
    return (nested, fixed)
  }()

  private static func argsUseNestedIndent(_ ident: String) -> Bool {
    return self.nested.contains(ident)
  }

  private static func argsUseFixedIndent(_ ident: String) -> Bool {
    return self.fixed.contains(ident)
  }

  private static func expandRange(_ range: NSRange, in str: NSString) -> NSRange {
    var start = range.location
    guard start >= 0 && start <= str.length else {
      return NSRange(location: 0, length: 0)
    }
    if start > 0 {
      start -= 1
      while start >= 0 && str.character(at: start) != NEWLINE {
        start -= 1
      }
      start += 1
    }
    let len = str.length
    var end = range.location + range.length
    while end < len && str.character(at: end) != NEWLINE {
      end += 1
    }
    return NSRange(location: start, length: end - start)
  }

  static func autoIndentLines(_ str: NSString,
                              range: NSRange,
                              tabWidth: Int) -> (String, NSRange, NSRange)? {
    let selectedRange = Self.expandRange(range.length == 0 ? NSRange(location: 0, length: str.length)
                                                           : range, in: str)
    let len = selectedRange.location + selectedRange.length
    var openParens = ContiguousArray<(Int, Bool)>()
    var index = 0
    // The lexical context at the end of the line parsed last. Lines that start within a
    // multi-line string literal, symbol or block comment are not re-indented.
    var continuation = SchemeLexicalContext.code
    func skipSpaces() {
      while index < len {
        let ch = str.character(at: index)
        if ch == SEMI {
          index += 1
          while index < len && str.character(at: index) != NEWLINE {
            index += 1
          }
          return
        } else if ch == NEWLINE {
          return
        }
        guard let scalar = UnicodeScalar(ch), WHITESPACES.contains(scalar) else {
          return
        }
        index += 1
      }
    }
    func parseIdent() -> String? {
      guard index < len else {
        return nil
      }
      let start = index
      let ch = str.character(at: index)
      if isSpecialInitialIdent(ch) {
        guard index + 1 < len else {
          index += 1
          return asString(ch)
        }
        let ch2 = str.character(at: index + 1)
        if isDigit(ch2) {
          return nil
        } else if isInitialIdent(ch2) || isSpecialInitialIdent(ch2) {
          index += 1
        } else {
          index += 1
          return asString(ch)
        }
      } else if !isInitialIdent(ch) {
        return nil
      }
      index += 1
      while index < len && isSubsequentIdent(str.character(at: index)) {
        index += 1
      }
      return str.substring(with: NSRange(location: start, length: index - start))
    }
    // Skips the rest of the string literal, symbol or block comment `continuation`. Returns
    // `false` if it continues on the next line.
    func skipMultiLineToken() -> Bool {
      while index < len {
        let ch = str.character(at: index)
        switch ch {
          case NEWLINE:
            return false
          case BACKSLASH where continuation != .blockComment:
            // An escaped line end continues the literal on the next line
            index += index + 1 < len && str.character(at: index + 1) != NEWLINE ? 2 : 1
          case DQUOTE where continuation == .string,
               BAR where continuation == .symbol:
            index += 1
            continuation = .code
            return true
          case BAR where continuation == .blockComment:
            index += 1
            if index < len && str.character(at: index) == HASH {
              index += 1
              continuation = .code
              return true
            }
          default:
            index += 1
        }
      }
      return false
    }
    func parseLine(indent: Int) {
      let start = index
      loop: while index < len {
        if continuation.isMultiLine && !skipMultiLineToken() {
          if index < len {
            index += 1
          }
          return
        }
        guard index < len else {
          return
        }
        let ch = str.character(at: index)
        switch ch {
          case SEMI:
            skipSpaces()
          case DQUOTE:
            index += 1
            continuation = .string
          case BAR:
            index += 1
            continuation = .symbol
          case HASH:
            index += 1
            if index < len {
              switch str.character(at: index) {
                case BAR:
                  index += 1
                  continuation = .blockComment
                case BACKSLASH:
                  // Character literal
                  index = min(index + 2, len)
                default:
                  break
              }
            }
          case LPAREN:
            var pos = index - start + indent
            var nestedIndent = false
            index += 1
            skipSpaces()
            if let ident = parseIdent() {
              skipSpaces()
              if index < str.length && str.character(at: index) == NEWLINE ||
                 Self.argsUseFixedIndent(ident) {
                pos += 2
              } else {
                pos = index - start + indent
              }
              nestedIndent = Self.argsUseNestedIndent(ident)
            } else if let outerParen = openParens.last, outerParen.1 {
              pos += 2
            } else {
              pos += 1
            }
            openParens.append((pos, nestedIndent))
          case RPAREN:
            if !openParens.isEmpty {
              openParens.removeLast()
            }
            index += 1
          case NEWLINE:
            index += 1
            return
          default:
            index += 1
        }
      }
    }
    let replacementStr = NSMutableString()
    var replacementFrom = -1
    var line = 1
    var requiresReplacement = false
    while index < len {
      // Manage replacement range
      if selectedRange.contains(index) && replacementFrom < 0 {
        replacementFrom = index
      }
      // Keep lines that start within a string literal, symbol or block comment as they are
      if continuation.isMultiLine {
        let lineStart = index
        parseLine(indent: 0)
        if replacementFrom >= 0 {
          replacementStr.append(
            str.substring(with: NSRange(location: lineStart, length: index - lineStart)))
        }
        line += 1
        continue
      }
      var actualIndent = 0
      // Determine current indentation
      scan: while index < len {
        switch str.character(at: index) {
          case SPACE:
            actualIndent += 1
          case TAB:
            actualIndent += tabWidth + (actualIndent % tabWidth)
          default:
            break scan
        }
        index += 1
      }
      // Determine corrected indentation
      let correctedIndent = openParens.last?.0 ?? 0
      // Parse rest of the line
      let contentStart = index
      parseLine(indent: replacementFrom >= 0 ? correctedIndent : actualIndent)
      // Create replacement line
      if replacementFrom >= 0 {
        requiresReplacement = requiresReplacement || correctedIndent != actualIndent
        replacementStr.append(String(repeating: " ", count: correctedIndent))
        replacementStr.append(
          str.substring(with: NSRange(location: contentStart, length: index - contentStart)))
      }
      line += 1
    }
    // Determine replacement range and replacement string
    if requiresReplacement {
      let replacementRange = NSRange(location: replacementFrom, length: len - replacementFrom)
      let newSelectedRange = NSRange(location: replacementFrom,
                                     length: range.length == 0 ? 0 : replacementStr.length)
      return (replacementStr as String, replacementRange, newSelectedRange)
    } else {
      return nil
    }
  }

  static func indent(string str: NSMutableString,
                     selectedRange: NSRange,
                     with character: String) -> NSRange {
    // Find the beginning of the current line
    var start = selectedRange.location
    var end = start + selectedRange.length
    while start > 0 && str.character(at: start - 1) != NEWLINE {
      start -= 1
    }
    str.replaceCharacters(in: NSRange(location: start, length: 0), with: character)
    end += 1
    // Indent remaining lines
    while start < end {
      while start < end  && str.character(at: start) != NEWLINE {
        start += 1
      }
      guard start < end else {
        break
      }
      start += 1
      guard start < end else {
        break
      }
      str.replaceCharacters(in: NSRange(location: start, length: 0), with: character)
      end += 1
    }
    // Determine new selection
    return NSRange(location: selectedRange.location + 1,
                   length: end - selectedRange.location - 1)
  }

  static func indent(textView: UITextView, with character: String) -> NSRange {
    let str = NSMutableString(string: textView.text)
    let selectedRange = textView.selectedRange
    var start = selectedRange.location
    var end = start + selectedRange.length
    // Find the beginning of the current line
    while start > 0 && str.character(at: start - 1) != NEWLINE {
      start -= 1
    }
    textView.undoManager?.beginUndoGrouping()
    defer {
      textView.undoManager?.endUndoGrouping()
    }
    if let pos = textView.position(from: textView.beginningOfDocument, offset: start),
       let rng = textView.textRange(from: pos, to: pos) {
      str.replaceCharacters(in: NSRange(location: start, length: 0), with: character)
      textView.replace(rng, withText: character)
      end += 1
    }
    // Indent remaining lines
    while start < end {
      while start < end  && str.character(at: start) != NEWLINE {
        start += 1
      }
      guard start < end else {
        break
      }
      start += 1
      guard start < end else {
        break
      }
      if let pos = textView.position(from: textView.beginningOfDocument, offset: start),
         let rng = textView.textRange(from: pos, to: pos) {
        str.replaceCharacters(in: NSRange(location: start, length: 0), with: character)
        textView.replace(rng, withText: character)
        end += 1
      }
    }
    // Determine new selection
    return NSRange(location: selectedRange.location + 1, length: end - selectedRange.location - 1)
  }

  static func outdent(string str: NSMutableString,
                      selectedRange: NSRange,
                      with character: String) -> NSRange? {
    let char = character.utf16.first!
    // Find the beginning of the current line
    var start = selectedRange.location
    var end = start + selectedRange.length
    while start > 0 && str.character(at: start - 1) != NEWLINE {
      start -= 1
    }
    var correction = 0
    // Remove first space if it exists
    if str.character(at: start) == char {
      str.replaceCharacters(in: NSRange(location: start, length: 1), with: "")
      end -= 1
      if selectedRange.location > 0 {
        correction = 1
      }
    }
    // Undent remaining lines
    while start < end {
      while start < end  && str.character(at: start) != NEWLINE {
        start += 1
      }
      guard start < end else {
        break
      }
      start += 1
      if start < end && str.character(at: start) == char {
        str.replaceCharacters(in: NSRange(location: start, length: 1), with: "")
        end -= 1
      }
    }
    // Did something change?
    guard end < selectedRange.location + selectedRange.length else {
      return nil
    }
    // Determine replacement range and replacement string
    return NSRange(location: selectedRange.location - correction,
                   length: end - selectedRange.location + correction)
  }

  static func outdent(textView: UITextView, with character: String) -> NSRange? {
    let char = character.utf16.first!
    let str = NSMutableString(string: textView.text)
    let selectedRange = textView.selectedRange
    var start = selectedRange.location
    var end = start + selectedRange.length
    let atLineStart = start <= str.length && start > 0 && str.character(at: start - 1) == NEWLINE
    // Find the beginning of the current line
    while start > 0 && str.character(at: start - 1) != NEWLINE {
      start -= 1
    }
    guard start < str.length else {
      return nil
    }
    var correction = 0
    // Remove first space if it exists
    textView.undoManager?.beginUndoGrouping()
    defer {
      textView.undoManager?.endUndoGrouping()
    }
    if str.character(at: start) == char {
      if let pos0 = textView.position(from: textView.beginningOfDocument, offset: start),
         let pos1 = textView.position(from: pos0, offset: 1),
         let rng = textView.textRange(from: pos0, to: pos1) {
        str.replaceCharacters(in: NSRange(location: start, length: 1), with: "")
        textView.replace(rng, withText: "")
        end -= 1
        if selectedRange.location > 0 {
          correction = 1
        }
      }
    }
    // Undent remaining lines
    while start < end {
      while start < end  && str.character(at: start) != NEWLINE {
        start += 1
      }
      guard start < end else {
        break
      }
      start += 1
      if start < end && str.character(at: start) == char {
        if let pos0 = textView.position(from: textView.beginningOfDocument, offset: start),
           let pos1 = textView.position(from: pos0, offset: 1),
           let rng = textView.textRange(from: pos0, to: pos1) {
          str.replaceCharacters(in: NSRange(location: start, length: 1), with: "")
          textView.replace(rng, withText: "")
          end -= 1
        }
      }
    }
    // Did something change?
    guard end < selectedRange.location + selectedRange.length else {
      return nil
    }
    // Determine new selected range
    return NSRange(
             location: selectedRange.location - correction + (atLineStart ? 1 : 0),
             length: max(end - selectedRange.location + correction - (atLineStart ? 1 : 0), 0))
  }

  /// Expand the current selection left and right to cover the full enclosing Lisp expression.
  static func selectEnclosingExpr(string str: NSString,
                                  selectedRange range: NSRange,
                                  smart: Bool) -> NSRange? {
    let start = TextFormatter.find(LPAREN,
                                   matching: RPAREN,
                                   from: range.location,
                                   to: 0,
                                   in: str,
                                   smart: smart,
                                   requireCode: false)
    guard start >= 0 else {
      return nil
    }
    let end = TextFormatter.find(RPAREN,
                                 matching: LPAREN,
                                 from: range.location - 1,
                                 to: str.length,
                                 in: str,
                                 smart: smart,
                                 requireCode: false)
    guard end >= 0 else {
      return nil
    }
    return NSRange(location: start, length: end - start + 1)
  }

  static func selectedName(in text: String, for range: NSRange) -> String? {
    let str = text as NSString
    let range = range.length == 0 ? self.nameRange(in: str, at: range.location) : range
    guard case 1...50 = range.length else {
      return nil
    }
    let name = str.substring(with: range)
                  .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
    return name.isEmpty ? nil : name
  }

  /// Returns true if `ch` does not belong to a name, e.g. a space or a parenthesis.
  static func isNameDelimiter(_ ch: UniChar) -> Bool {
    return isSpace(ch) || ch == LPAREN || ch == RPAREN || ch == LBRACKET || ch == RBRACKET ||
           ch == SEMI || ch == QUOTE || ch == DQUOTE
  }

  static func nameRange(in str: NSString, at: Int, moveRight: Bool = true) -> NSRange {
    var i = at - 1
    while i >= 0 && i < str.length {
      let ch = str.character(at: i)
      if isSpace(ch) || ch == LPAREN || ch == RPAREN || ch == LBRACKET || ch == RBRACKET ||
         ch == SEMI || ch == QUOTE || ch == DQUOTE {
        break
      }
      i -= 1
    }
    let start = i + 1
    i = at
    if moveRight {
      while i >= 0 && i < str.length {
        let ch = str.character(at: i)
        if isSpace(ch) || ch == LPAREN || ch == RPAREN || ch == LBRACKET || ch == RBRACKET ||
          ch == SEMI || ch == QUOTE || ch == DQUOTE {
          break
        }
        i += 1
      }
    }
    return i > start ? NSRange(location: start, length: i - start)
                     : NSRange(location: at, length: 0)
  }

  /// Find the character `ch` matching the character `with` at index `from` between the indices
  /// `from` and `to`. If `from` is less than `to`, then search forward, if `to` is less than
  /// `from`, search backward. Returns -1 if there is no matching character. If `smart` is set,
  /// only code is considered, i.e. string literals, symbols, comments and character literals
  /// are skipped; `contexts` is the text with the lexical context that the syntax highlighter
  /// recorded, if it is up-to-date. If `requireCode` is set, the character at `from` needs to
  /// be code as well.
  static func find(_ ch: UniChar,
                   matching with: UniChar,
                   from: Int,
                   to: Int,
                   in str: NSString,
                   smart: Bool,
                   contexts: NSAttributedString? = nil,
                   requireCode: Bool = true) -> Int {
    guard smart else {
      return self.simpleFind(ch, matching: with, from: from, to: to, in: str)
    }
    if let contexts {
      return self.smartFind(ch, matching: with, from: from, to: to, in: str,
                            contexts: contexts, offset: 0, requireCode: requireCode)
    }
    // Determine the lexical context of the relevant part of the text
    let end = min(max(from + 1, to), str.length)
    guard end > 0 else {
      return -1
    }
    return self.smartFind(ch, matching: with, from: from, to: to, in: str,
                          contexts: self.lexicalContexts(of: str, to: end),
                          offset: 0, requireCode: requireCode)
  }

  /// A highlighter that is only used to determine the lexical context of Scheme code.
  private static let lexer = SchemeSyntaxHighlighter(
    palette: SchemeSyntaxPalette(text: .label,
                                 parens: .label,
                                 literals: .label,
                                 comments: .label,
                                 docuIdent: .label),
    isDocumented: nil)

  /// Returns the first `end` characters of `str` with their lexical context.
  private static func lexicalContexts(of str: NSString, to end: Int) -> NSAttributedString {
    let contexts = NSMutableAttributedString(
      string: str.substring(with: NSRange(location: 0, length: end)))
    Self.lexer.highlight(contexts, contexts.string as NSString,
                         NSRange(location: 0, length: contexts.length))
    return contexts
  }

  /// Returns true if the Scheme code `str` is incomplete: it ends within a string literal, a
  /// `|...|` symbol or a `#|...|#` block comment, or it has opening parentheses that are not
  /// closed yet. Parentheses in literals, comments and character literals such as `#\(` do not
  /// count. Code with a closing parenthesis that has no opening one is not incomplete: LispKit
  /// rejects it no matter what follows. A console input that is incomplete is not submitted if
  /// balanced parentheses, strings, and comments are required.
  static func isIncomplete(_ str: String) -> Bool {
    let ns = str as NSString
    guard ns.length > 0 else {
      return false
    }
    let contexts = self.lexicalContexts(of: ns, to: ns.length)
    if contexts.schemeLexicalContext(before: ns.length).isMultiLine {
      return true
    }
    // Count the parentheses of plain code, which has no lexical context attribute
    var open = 0
    contexts.enumerateAttribute(.schemeLexicalContext,
                                in: NSRange(location: 0, length: ns.length)) { value, range, stop in
      guard value == nil else {
        return
      }
      for i in range.location..<(range.location + range.length) {
        switch ns.character(at: i) {
          case LPAREN:
            open += 1
          case RPAREN:
            open -= 1
            if open < 0 {
              stop.pointee = true
              return
            }
          default:
            break
        }
      }
    }
    return open > 0
  }

  /// The lexical context of the position `index` in the Scheme code of `textView`, i.e.
  /// between the characters at `index - 1` and `index`.
  static func lexicalContext(before index: Int, in textView: UITextView) -> SchemeLexicalContext {
    let textStorage = textView.textStorage
    guard index > 0 && index <= textStorage.length else {
      return .code
    }
    if let delegate = (textView as? CodeEditorTextView)?.textStorageDelegate,
       delegate.tracksLexicalContext {
      delegate.completeLexicalContext()
      return textStorage.schemeLexicalContext(before: index)
    }
    return self.lexicalContexts(of: textStorage.string as NSString, to: index)
      .schemeLexicalContext(before: index)
  }

  /// The text of `textView` with the lexical context of its Scheme code, if the syntax
  /// highlighter records it.
  static func lexicalContexts(of textView: UITextView) -> NSAttributedString? {
    guard let delegate = (textView as? CodeEditorTextView)?.textStorageDelegate,
          delegate.tracksLexicalContext else {
      return nil
    }
    delegate.completeLexicalContext()
    return textView.textStorage
  }

  /// Find matching parenthesis between the indices `from` and `to`. If `from` < `to`,
  /// then search forward, if `to` < `from`, search backward.
  static private func simpleFind(_ ch: UniChar,
                                 matching with: UniChar,
                                 from: Int,
                                 to: Int,
                                 in str: NSString) -> Int {
    var open = 0
    if to < from {
      var i = from - 1
      while i >= to {
        if str.character(at: i) == with {
          open += 1
        } else if str.character(at: i) == ch {
          if open == 0 {
            return i
          }
          open -= 1
        }
        i -= 1
      }
    } else if to > from {
      var i = from + 1
      while i < to {
        if str.character(at: i) == with {
          open += 1
        } else if str.character(at: i) == ch {
          if open == 0 {
            return i
          }
          open -= 1
        }
        i += 1
      }
    }
    return -1
  }

  /// Find matching parenthesis between the indices `from` and `to`. If `from` < `to`,
  /// then search forward, if `to` < `from`, search backward. This function only considers
  /// characters that are code according to the lexical context recorded in `contexts`, whose
  /// first character corresponds to the character at index `offset` in `str`; it covers at
  /// least the characters between `from` and `to`.
  static private func smartFind(_ ch: UniChar,
                                matching with: UniChar,
                                from: Int,
                                to: Int,
                                in str: NSString,
                                contexts: NSAttributedString,
                                offset: Int,
                                requireCode: Bool) -> Int {
    // Ignore, if the character at index `from` is not code
    if requireCode && from < offset + contexts.length && from >= offset &&
       contexts.schemeLexicalContext(at: from - offset) != .code {
      return -1
    }
    // Find matching character, skipping runs of characters that are not code
    var open = 0
    var run = NSRange(location: 0, length: 0)
    if to < from {
      var i = min(from, offset + contexts.length) - 1
      let lower = max(to, offset)
      while i >= lower {
        let context = contexts.schemeLexicalContext(at: i - offset, effectiveRange: &run)
        let runStart = max(run.location + offset, lower)
        if context == .code {
          while i >= runStart {
            let c = str.character(at: i)
            if c == with {
              open += 1
            } else if c == ch {
              if open == 0 {
                return i
              }
              open -= 1
            }
            i -= 1
          }
        } else {
          i = runStart - 1
        }
      }
    } else if to > from {
      var i = max(from + 1, offset)
      let upper = min(to, offset + contexts.length)
      while i < upper {
        let context = contexts.schemeLexicalContext(at: i - offset, effectiveRange: &run)
        let runEnd = min(run.location + run.length + offset, upper)
        if context == .code {
          while i < runEnd {
            let c = str.character(at: i)
            if c == with {
              open += 1
            } else if c == ch {
              if open == 0 {
                return i
              }
              open -= 1
            }
            i += 1
          }
        } else {
          i = runEnd
        }
      }
    }
    return -1
  }

  static func curLineRange(_ str: NSString, _ selectedRange: NSRange) -> NSRange {
    var start = selectedRange.location
    var end = start + selectedRange.length
    // Find the beginning of the line of the start of the selected range
    while start > 0 && str.character(at: start - 1) != NEWLINE {
      start -= 1
    }
    // Find the end of the line of the end of the selected range
    while end < str.length && str.character(at: end) != NEWLINE {
      end += 1
    }
    if end < str.length {
      end += 1
    }
    return NSRange(location: start, length: end - start)
  }
}
