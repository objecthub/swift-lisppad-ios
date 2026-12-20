//
//  CodeEditorTextStorageDelegate.swift
//  LispPad
//
//  Created by Matthias Zenger on 28/03/2021.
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

import UIKit
import LispKit

final class CodeEditorTextStorageDelegate: NSObject, NSTextStorageDelegate {
  
  /// Is this powering the console input?
  let console: Bool
  
  /// The type of the editor (Scheme, Markdown, or Other)
  var editorType: FileExtensions.EditorType
  
  /// A reference to the documentation manager
  let docManager: DocumentationManager
  
  init(console: Bool, editorType: FileExtensions.EditorType, docManager: DocumentationManager) {
    self.console = console
    self.editorType = editorType
    self.docManager = docManager
  }
  
  private var markupIdent: Bool {
    return self.console ? UserSettings.standard.consoleMarkupIdent
                        : UserSettings.standard.schemeMarkupIdent
  }
  
  private var schemeHighlightSyntax: Bool {
    return self.console ? UserSettings.standard.consoleHighlightSyntax
                        : UserSettings.standard.schemeHighlightSyntax
  }
  
  /// Does the text storage record the lexical context of Scheme code in the
  /// `schemeLexicalContext` attribute? Parenthesis matching relies on it if this is `true`.
  var tracksLexicalContext: Bool {
    return self.editorType == .scheme && self.schemeHighlightSyntax
  }

  /// Number of characters beyond the edited lines that are highlighted right away if an edit
  /// changes the lexical context of the code that follows, e.g. when it opens a string
  /// literal. The rest is highlighted in the background.
  var synchronousHighlightingLimit = 8_192

  /// Number of characters highlighted in one go in the background.
  var deferredHighlightingLimit = 32_768

  /// The location of the line from which on Scheme code still needs to be highlighted, and the
  /// text storage. Everything before this location is highlighted.
  private var pendingSchemeHighlighting: (location: Int, textStorage: NSTextStorage)? = nil

  /// Is highlighting in the background scheduled?
  private var deferredHighlightingScheduled = false

  /// Number of characters highlighted after edits (for tests).
  private(set) var incrementallyHighlightedCharacters = 0

  /// Is the text storage being highlighted in the background or as a whole? This only changes
  /// attributes, which does not require highlighting again.
  private var highlightingInBackground = false

  private func schemeHighlighter() -> SchemeSyntaxHighlighter {
    let settings = UserSettings.standard
    return SchemeSyntaxHighlighter(
      palette: SchemeSyntaxPalette(text: settings.textColor,
                                   parens: settings.parensColor,
                                   literals: settings.literalsColor,
                                   comments: settings.commentsColor,
                                   docuIdent: settings.docuIdentColor),
      isDocumented: self.markupIdent ? self.docManager.documentationAvailable : nil)
  }

  /// Highlights the Scheme code of `textStorage` after an edit of the characters in
  /// `editedRange`, which changed the length of the text by `delta`. Highlights the edited lines
  /// and then, if the lexical context at their end changed (e.g. because the edit opened or
  /// closed a multi-line string literal), the following lines until the lexical context is the
  /// same as before the edit.
  private func highlightSchemeSyntax(_ textStorage: NSTextStorage,
                                     _ str: NSString,
                                     editedRange: NSRange,
                                     changeInLength delta: Int) {
    var start = str.lineRange(for: NSRange(location: editedRange.location, length: 0)).location
    if let pending = self.pendingSchemeHighlighting {
      // Move the location of the pending highlighting along with the edit
      var location = pending.location
      if editedRange.location + editedRange.length - delta <= location {
        location += delta
      } else if editedRange.location < location {
        location = editedRange.location
      }
      location = str.lineRange(for: NSRange(location: min(location, str.length),
                                            length: 0)).location
      if location <= start {
        // The edit is in the part that still needs to be highlighted
        start = location
        self.pendingSchemeHighlighting = nil
      } else {
        self.pendingSchemeHighlighting = (location, textStorage)
      }
    }
    let editedLinesEnd = str.lineRange(for: editedRange).upperBound
    self.highlightSchemeSyntax(textStorage, str,
                               with: self.schemeHighlighter(),
                               from: start,
                               through: editedLinesEnd,
                               unchangedFrom: editedRange.location + editedRange.length,
                               limit: editedLinesEnd + self.synchronousHighlightingLimit)
  }

  /// Highlights the Scheme code of `textStorage` from the line starting at `start` at least up
  /// to `minEnd`, and then until the lexical context at a line end that was not changed by an
  /// edit, i.e. a line end at or beyond `unchangedFrom`, is the same as before. Stops at the
  /// first line end beyond `limit`, and highlights the rest in the background. Returns the
  /// location up to which it highlighted the code.
  @discardableResult
  private func highlightSchemeSyntax(_ textStorage: NSTextStorage,
                                     _ str: NSString,
                                     with highlighter: SchemeSyntaxHighlighter,
                                     from start: Int,
                                     through minEnd: Int,
                                     unchangedFrom: Int,
                                     limit: Int) -> Int {
    let length = str.length
    var location = start
    var context = textStorage.schemeLexicalContext(before: location)
    var end = max(minEnd, location)
    var chunk = 1024
    while location < length {
      if end <= location {
        // Highlight the following lines in chunks of growing size
        end = str.lineRange(for: NSRange(location: min(location + chunk, length - 1),
                                         length: 0)).upperBound
        chunk *= 2
      }
      end = min(end, length)
      // The lexical context before the edit at the end of the chunk
      let check = end < length && end > unchangedFrom
      let previous = check ? textStorage.schemeLexicalContext(before: end) : .code
      context = highlighter.highlight(textStorage, str,
                                      NSRange(location: location, length: end - location),
                                      in: context)
      self.incrementallyHighlightedCharacters += end - location
      location = end
      if check && context == previous {
        // The code that follows is highlighted already
        if let pending = self.pendingSchemeHighlighting, pending.location <= location {
          self.pendingSchemeHighlighting = nil
        }
        return location
      } else if location >= limit && location < length {
        self.pendingSchemeHighlighting = (location, textStorage)
        self.scheduleDeferredHighlighting()
        return location
      }
    }
    self.pendingSchemeHighlighting = nil
    return location
  }

  /// Highlights the rest of the Scheme code in the background, i.e. after the current event.
  private func scheduleDeferredHighlighting() {
    guard !self.deferredHighlightingScheduled else {
      return
    }
    self.deferredHighlightingScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else {
        return
      }
      self.deferredHighlightingScheduled = false
      self.highlightPendingSchemeSyntax(limit: self.deferredHighlightingLimit)
    }
  }

  /// Highlights Scheme code that still needs to be highlighted after an edit, i.e. code that
  /// the edit pushed into or out of a multi-line string literal, symbol or block comment, up
  /// to `limit` characters (and then schedules the rest).
  private func highlightPendingSchemeSyntax(limit: Int) {
    guard let pending = self.pendingSchemeHighlighting,
          self.tracksLexicalContext,
          !self.highlightingInBackground else {
      return
    }
    let textStorage = pending.textStorage
    let str = textStorage.string as NSString
    guard pending.location < str.length else {
      self.pendingSchemeHighlighting = nil
      return
    }
    self.highlightingInBackground = true
    textStorage.beginEditing()
    let end = self.highlightSchemeSyntax(textStorage, str,
                                         with: self.schemeHighlighter(),
                                         from: pending.location,
                                         through: pending.location,
                                         unchangedFrom: 0,
                                         limit: limit < Int.max - pending.location
                                                  ? pending.location + limit
                                                  : Int.max)
    textStorage.endEditing()
    self.highlightingInBackground = false
    // Edits of text whose attributes are not fixed are much slower
    textStorage.ensureAttributesAreFixed(in: NSRange(location: pending.location,
                                                     length: end - pending.location))
  }

  /// Highlights the Scheme code that still needs to be highlighted after an edit right away,
  /// such that the lexical context that the text storage records is complete and up-to-date.
  func completeLexicalContext() {
    self.highlightPendingSchemeSyntax(limit: Int.max)
  }
  
  private func codeBlockOpen(_ str: NSString, _ end: Int) -> Bool {
    var open = false
    var emptyPrefix = true
    var start = self.skipSpaces(in: str, from: 0, end: end)
    while start < end {
      let ch = str.character(at: start)
      switch ch {
        case NEWLINE:
          start = self.skipSpaces(in: str, from: start + 1, end: end)
          guard start < end else {
            return open
          }
          emptyPrefix = true
          continue
        case BQUOTE:
          if emptyPrefix &&
             start + 2 < end &&
             str.character(at: start + 1) == BQUOTE &&
             str.character(at: start + 2) == BQUOTE {
            open = !open
            start += 2
          }
        default:
          break
      }
      start += 1
      emptyPrefix = false
    }
    return open
  }
  
  private func highlightMarkdownSyntax(_ textStorage: NSTextStorage,
                                       _ str: NSString,
                                       _ range: NSRange) {
    textStorage.addAttribute(.foregroundColor, value: UserSettings.standard.textColor, range: range)
    var start = range.location
    let end = range.location + range.length
    var escaped = false
    var emptyPrefix: Bool
    if self.codeBlockOpen(str, range.location) {
      let endblock = self.skipCodeBlock(in: str, from: start, end: end) ?? (end - 1)
      let highlightRange = NSRange(location: start, length: endblock - start + 1)
      textStorage.addAttribute(.foregroundColor,
                               value: UserSettings.standard.codeColor,
                               range: highlightRange)
      /* textStorage.addAttribute(.backgroundColor,
                               value: self.codeBackground,
                               range: str.lineRange(for: highlightRange)) */
      start = endblock + 1
      emptyPrefix = false
    } else {
      while start < end && isSpaceOnly(str.character(at: start)) {
        start += 1
      }
      emptyPrefix = true
    }
    while start < end {
      let ch = str.character(at: start)
      switch ch {
        case BACKSLASH:
          escaped = !escaped
        case NEWLINE:
          start = self.skipSpaces(in: str, from: start + 1, end: end)
          guard start < end else {
            return
          }
          emptyPrefix = true
          escaped = false
          continue
        case HASH:
          if emptyPrefix && start + 1 < end {
            let beginHeader = start
            start += 1
            let isTopHeader = str.character(at: start) != HASH
            while start < end && str.character(at: start) != NEWLINE {
              start += 1
            }
            textStorage.addAttribute(
              .foregroundColor,
              value: isTopHeader ? UserSettings.standard.headerColor
                                 : UserSettings.standard.subheaderColor,
              range: NSRange(location: beginHeader, length: start - beginHeader))
            start -= 1
          }
          escaped = false
        case GREATERE:
          if emptyPrefix && start + 1 < end && isSpaceOnly(str.character(at: start + 1)) {
            let beginBlockquote = start
            while start < end && str.character(at: start) != NEWLINE {
              start += 1
            }
            textStorage.addAttribute(
              .foregroundColor,
              value: UserSettings.standard.blockquoteColor,
              range: NSRange(location: beginBlockquote, length: start - beginBlockquote))
            start = beginBlockquote + 1
          }
        case D0, D1, D2, D3, D4, D5, D6, D7, D8, D9:
          if emptyPrefix && start + 2 < end {
            let beginBullet = start
            start += 1
            scan: while start < end {
              switch str.character(at: start) {
                case D0, D1, D2, D3, D4, D5, D6, D7, D8, D9:
                  break
                default:
                  break scan
              }
              start += 1
            }
            if start + 1 < end &&
               str.character(at: start) == DOT &&
               isSpaceOnly(str.character(at: start + 1)) {
              textStorage.addAttribute(
                .foregroundColor,
                value: UserSettings.standard.bulletsColor,
                range: NSRange(location: beginBullet, length: start - beginBullet + 1))
            }
          }
          escaped = false
        case DASH:
          if emptyPrefix && start + 1 < end && isSpaceOnly(str.character(at: start + 1)) {
            if let lend = self.lineEnd(in: str, char: DASH, start: start, end: end) {
              textStorage.addAttribute(.foregroundColor,
                                       value: UserSettings.standard.subheaderColor,
                                       range: NSRange(location: start, length: lend - start))
              start = lend - 1
            } else {
              textStorage.addAttribute(.foregroundColor,
                                       value: UserSettings.standard.bulletsColor,
                                       range: NSRange(location: start, length: 1))
            }
          } else if emptyPrefix && start + 2 < end,
                 let lend = self.lineEnd(in: str, char: DASH, start: start, end: end) {
            textStorage.addAttribute(.foregroundColor,
                                     value: UserSettings.standard.subheaderColor,
                                     range: NSRange(location: start, length: lend - start))
            start = lend - 1
          }
          escaped = false
        case STAR:
          if emptyPrefix && start + 1 < end && isSpaceOnly(str.character(at: start + 1)) {
            if let lend = self.lineEnd(in: str, char: STAR, start: start, end: end) {
              textStorage.addAttribute(.foregroundColor,
                                       value: UserSettings.standard.headerColor,
                                       range: NSRange(location: start, length: lend - start))
              start = lend - 1
            } else {
              textStorage.addAttribute(.foregroundColor,
                                       value: UserSettings.standard.bulletsColor,
                                       range: NSRange(location: start, length: 1))
            }
          } else if !escaped,
                    let i = self.findInParagraph(STAR, in: str, start: start + 1, end: end) {
            if start > 1 && i + 1 < end &&
               str.character(at: start - 1) == STAR && str.character(at: i + 1) == STAR {
              textStorage.addAttribute(.foregroundColor,
                                       value: UserSettings.standard.emphasisColor,
                                       range: NSRange(location: start - 1, length: i - start + 3))
            } else {
              textStorage.addAttribute(.foregroundColor,
                                       value: UserSettings.standard.emphasisColor,
                                       range: NSRange(location: start, length: i - start + 1))
            }
            start = i
          } else if emptyPrefix && start + 2 < end,
                    let lend = self.lineEnd(in: str, char: STAR, start: start, end: end) {
            textStorage.addAttribute(.foregroundColor,
                                     value: UserSettings.standard.headerColor,
                                     range: NSRange(location: start, length: lend - start))
            start = lend - 1
          }
          escaped = false
        case USCORE:
          if !escaped, let i = self.findInParagraph(USCORE, in: str, start: start + 1, end: end) {
            if start > 1 && i + 1 < end &&
              str.character(at: start - 1) == USCORE && str.character(at: i + 1) == USCORE {
              textStorage.addAttribute(.foregroundColor,
                                       value: UserSettings.standard.emphasisColor,
                                       range: NSRange(location: start - 1, length: i - start + 3))
            } else {
              textStorage.addAttribute(.foregroundColor,
                                       value: UserSettings.standard.emphasisColor,
                                       range: NSRange(location: start, length: i - start + 1))
            }
            start = i
          } else if emptyPrefix && start + 2 < end,
                    let lend = self.lineEnd(in: str, char: USCORE, start: start, end: end) {
            textStorage.addAttribute(.foregroundColor,
                                     value: UserSettings.standard.subheaderColor,
                                     range: NSRange(location: start, length: lend - start))
            start = lend - 1
          }
          escaped = false
        case BQUOTE:
          if emptyPrefix &&
             start + 2 < end &&
             str.character(at: start + 1) == BQUOTE &&
             str.character(at: start + 2) == BQUOTE {
            let endblock = self.skipCodeBlock(in: str, from: start + 3, end: end) ?? (end - 1)
            let highlightRange = NSRange(location: start, length: endblock - start + 1)
            textStorage.addAttribute(.foregroundColor,
                                     value: UserSettings.standard.codeColor,
                                     range: highlightRange)
            /* textStorage.addAttribute(.backgroundColor,
                                     value: self.codeBackground,
                                     range: str.lineRange(for: highlightRange)) */
            start = endblock
          } else if !escaped,
                    let i = self.findInParagraph(BQUOTE, in: str, start: start + 1, end: end) {
            textStorage.addAttribute(.foregroundColor,
                                     value: UserSettings.standard.codeColor,
                                     range: NSRange(location: start, length: i - start + 1))
            start = i
          }
          escaped = false
        case EQUAL:
          if emptyPrefix && start + 1 < end && str.character(at: start + 1) == EQUAL {
            var i = start + 1
            while i < end && str.character(at: i) == EQUAL {
              i += 1
            }
            while i < end && isSpaceOnly(str.character(at: i)) {
              i += 1
            }
            if i == end || str.character(at: i) == NEWLINE {
              textStorage.addAttribute(.foregroundColor,
                                       value: UserSettings.standard.headerColor,
                                       range: NSRange(location: start, length: i - start))
              start = i - 1
            }
          }
          escaped = false
        default:
          escaped = false
      }
      start += 1
      emptyPrefix = false
    }
  }
  
  private func lineEnd(in str: NSString, char: unichar, start: Int, end: Int) -> Int? {
    var i = start + 1
    var stars = 1
    while i < end {
      let ch = str.character(at: i)
      if ch == char {
        stars += 1
      } else if !isSpaceOnly(ch) {
        break
      }
      i += 1
    }
    if stars > 2 && (i == end || str.character(at: i) == NEWLINE) {
      return i
    } else {
      return nil
    }
  }
  
  private func skipSpaces(in str: NSString, from n: Int, end: Int) -> Int {
    var start = n
    while start < end && isSpaceOnly(str.character(at: start)) {
      start += 1
    }
    return start
  }
  
  private func skipCodeBlock(in str: NSString, from n: Int, end: Int) -> Int? {
    var start = n
    var emptyPrefix = false
    while start < end {
      switch str.character(at: start) {
        case NEWLINE:
          start = self.skipSpaces(in: str, from: start + 1, end: end)
          guard start < end else {
            return nil
          }
          emptyPrefix = true
          continue
        case BQUOTE:
          if emptyPrefix &&
             start + 2 < end &&
             str.character(at: start + 1) == BQUOTE &&
             str.character(at: start + 2) == BQUOTE {
            return start + 2
          }
        default:
          break
      }
      start += 1
      emptyPrefix = false
    }
    return nil
  }
  
  private func findInParagraph(_ tch: unichar, in str: NSString, start: Int, end: Int) -> Int? {
    guard start + 1 < end else {
      return nil // not enough space to find in paragraph
    }
    guard !isSpace(str.character(at: start)) else {
      return nil // range cannot start with a whitespace
    }
    var escaped = false
    var i = start
    var pch = SPACE
    var ch = SPACE
    while i < end {
      pch = ch
      ch = str.character(at: i)
      switch ch {
        case tch:
          if escaped {
            escaped = false
            i += 1
          } else {
            return isSpace(pch) ? nil : i
          }
        case BACKSLASH:
          escaped = !escaped
          i += 1
        case NEWLINE:
          escaped = false
          i += 1
          guard i < end else {
            return nil // text ended
          }
          pch = ch
          ch = str.character(at: i)
          // scan next line
          while i < end && isSpaceOnly(ch) {
            i += 1
            pch = ch
            ch = str.character(at: i)
          }
          guard i < end else {
            return nil // text ended
          }
          switch ch {
            case tch:
              return nil // target character preceeded by whitespace
            case HASH:
              return nil // new header
            case NEWLINE:
              return nil // new paragraph
            default:
              continue
          }
        default:
          escaped = false
          i += 1
      }
    }
    return nil // text ended
  }
  
  func highlight(_ textStorage: NSTextStorage) {
    // Change all attributes in one go, without highlighting edited lines in between
    let inBackground = self.highlightingInBackground
    self.highlightingInBackground = true
    textStorage.beginEditing()
    self.highlightAll(textStorage)
    textStorage.endEditing()
    self.highlightingInBackground = inBackground
    // The text storage fixes attributes lazily after an edit; fix them right away, since edits
    // of text whose attributes are not fixed are much slower
    textStorage.ensureAttributesAreFixed(in: NSRange(location: 0, length: textStorage.length))
  }

  private func highlightAll(_ textStorage: NSTextStorage) {
    let str = textStorage.string as NSString
    let range = NSRange(location: 0, length: textStorage.length)
    textStorage.removeAttribute(.foregroundColor, range: range)
    textStorage.removeAttribute(.schemeLexicalContext, range: range)
    self.pendingSchemeHighlighting = nil
    switch self.editorType {
      case .scheme:
        if self.schemeHighlightSyntax {
          self.schemeHighlighter().highlight(textStorage, str, range)
          return
        }
      case .markdown:
        if UserSettings.standard.markdownHighlightSyntax {
          self.highlightMarkdownSyntax(textStorage, str, range)
          return
        }
      case .other:
        break
    }
    textStorage.addAttribute(.foregroundColor, value: UserSettings.standard.textColor, range: range)
  }
  
  private func extendedParagraphRange(in str: NSString, editedRange: NSRange) -> NSRange {
    let range = str.paragraphRange(for: editedRange)
    let prevRange = range.location > 0
                  ? str.paragraphRange(for: NSRange(location: range.location - 1, length: 0))
                  : NSRange(location: range.location, length: 0)
    return NSRange(location: prevRange.location,
                   length: str.length - prevRange.location)
  }
  
  @objc func textStorage(_ textStorage: NSTextStorage,
                         didProcessEditing editedMask: NSTextStorage.EditActions,
                         range editRange: NSRange,
                         changeInLength delta: Int) {
    // Highlighting in the background only changes attributes
    guard !self.highlightingInBackground else {
      return
    }
    let str = textStorage.string as NSString
    if self.tracksLexicalContext {
      self.highlightSchemeSyntax(textStorage, str, editedRange: editRange, changeInLength: delta)
      return
    }
    self.pendingSchemeHighlighting = nil
    // Find the range for which to redo the syntax highlighting
    let range: NSRange
    if self.editorType == .scheme {
      range = str.lineRange(for: editRange)
    } else {
      range = self.extendedParagraphRange(in: str, editedRange: editRange)
    }
    // Remove attribution in edited range
    textStorage.removeAttribute(.foregroundColor, range: range)
    // Add syntax highlighting
    switch self.editorType {
      case .scheme:
        break
      case .markdown:
        if UserSettings.standard.markdownHighlightSyntax {
          self.highlightMarkdownSyntax(textStorage, str, range)
        }
      case .other:
        break
    }
  }
}
