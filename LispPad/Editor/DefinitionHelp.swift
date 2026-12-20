//
//  DefinitionHelp.swift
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
/// What a name defined by a program or bound in a session stands for.
///
enum CompletionKind: String, CaseIterable {
  case procedure
  case syntax
  case variable
  case type
  case constructor
}

///
/// Documentation strings, such as `"Increments n."` in `(define (foo n) "Increments n." (+ n 1))`.
/// They are plain text, unless their first character is `~`: then the rest of the string is
/// Markdown.
///
enum Docstring {

  /// The first character of a documentation string written in Markdown
  static let markdownMarker: Character = "~"

  /// Returns true if `str` has content, i.e. if something remains apart from white space and
  /// the Markdown marker. A documentation string without content is treated like no
  /// documentation string at all. This does not allocate memory.
  static func hasContent(_ str: String) -> Bool {
    var chars = str.drop(while: \.isWhitespace)
    if chars.first == Self.markdownMarker {
      chars = chars.dropFirst()
    }
    return chars.contains { !$0.isWhitespace }
  }

  /// Returns `str` without white space at its ends and without the indentation that the lines
  /// after the first line have in common. The indentation of the lines after the first line
  /// usually reflects the indentation of the code. Returns `nil` if `str` has no content.
  static func normalized(_ str: String) -> String? {
    guard Self.hasContent(str) else {
      return nil
    }
    var lines = str.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline })
                   .map(String.init)
    let indentation = lines.dropFirst()
      .filter { !$0.allSatisfy(\.isWhitespace) }
      .map { $0.prefix(while: { $0 == " " || $0 == "\t" }).count }
      .min() ?? 0
    for i in lines.indices.dropFirst() {
      lines[i] = String(lines[i].dropFirst(min(indentation, lines[i].count)))
    }
    return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Splits a normalized documentation string into its format and its text, which does not
  /// include the Markdown marker
  static func content(_ doc: String) -> (markdown: Bool, text: String) {
    if doc.first == Self.markdownMarker {
      return (true, String(doc.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return (false, doc)
  }
}

///
/// The quick help for a name defined by the program in an editor or bound in a session, e.g.
/// for `foo` in `(define (foo n) "Increment n" (+ n 1))`. It is shown like the documentation of
/// a library definition: a header naming where the definition comes from and the kind of the
/// definition, the signature, and the documentation string (see `Docstring`).
/// `DocumentationManager.documentation(for:definition:)` puts it before the library
/// documentation of the name.
///
struct DefinitionHelp: Equatable {

  /// The defined name
  let name: String

  /// What the name stands for
  let kind: CompletionKind

  /// The signature, e.g. `(foo n)`, if it is known
  let signature: String?

  /// The documentation string, as `Docstring.normalized` returns it, if there is one
  let documentation: String?

  /// Where the definition comes from, e.g. `Defined in this program, line 12`
  let origin: String

  /// Returns the quick help for a definition of a program, or `nil` if the program does not
  /// define `name`. `text` is the text of the program, which is used to determine the line of
  /// the definition.
  static func program(_ definitions: [SchemeDefinition],
                      name: String,
                      text: NSString) -> DefinitionHelp? {
    guard let definition = definitions.first(where: { $0.name == name }) else {
      return nil
    }
    var line = 1
    let end = min(definition.range.location, text.length)
    var i = 0
    while i < end {
      if text.character(at: i) == 0x0A {
        line += 1
      }
      i += 1
    }
    return DefinitionHelp(name: name,
                          kind: definition.kind,
                          signature: definition.signature,
                          documentation: definition.documentation,
                          origin: "Defined in this program, line \(line)")
  }
}
