//
//  Completions.swift
//  LispPad
//
//  Created by Matthias Zenger on 21/12/2026.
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
import MarkdownKit

extension CompletionKind {

  /// The letter of the badge shown in front of a completion
  var badge: String {
    switch self {
      case .procedure: return "P"
      case .syntax: return "S"
      case .variable: return "V"
      case .type: return "T"
      case .constructor: return "C"
    }
  }

  /// The kind of a symbol of the library documentation of the given type, e.g. `procedure`
  init(documentationType type: String) {
    switch type {
      case "procedure", "predicate", "generic procedure", "goal":
        self = .procedure
      case "syntax", "special form", "macro":
        self = .syntax
      case "class", "record type", "type":
        self = .type
      default:
        self = .variable
    }
  }
}

///
/// A completion: a name with the kind of the name and, if known, its signature and a short
/// documentation.
///
struct CompletionItem: Equatable {

  /// Where a completion comes from
  enum Source: Equatable {
    /// A definition of the edited program
    case program
    /// A binding of the environment of a session
    case session
    /// The library documentation
    case library
  }

  /// The completed name
  let name: String

  /// What the name stands for
  var kind: CompletionKind

  /// The signature, e.g. `(square x)`, shown instead of the name if it is known
  var signature: String?

  /// A short documentation, e.g. the first paragraph of the library documentation
  var documentation: String?

  /// The type of a documented symbol, e.g. `parameter object`
  var type: String?

  /// The name of the library documenting the symbol, e.g. `(lispkit base)`
  var library: String?

  /// Where the completion comes from
  let source: Source

  init(name: String,
       kind: CompletionKind,
       signature: String? = nil,
       documentation: String? = nil,
       type: String? = nil,
       library: String? = nil,
       source: Source) {
    self.name = name
    self.kind = kind
    self.signature = signature
    self.documentation = documentation
    self.type = type
    self.library = library
    self.source = source
  }

  /// A line describing what the completion is and where it comes from, e.g.
  /// `procedure · (lispkit base)` or `procedure defined in this program`
  var summary: String {
    let type = self.type ?? self.kind.rawValue
    switch self.source {
      case .program:
        return "\(type) defined in this program"
      case .session:
        if let library = self.library {
          return "\(type) bound in this session · \(library)"
        }
        return "\(type) bound in this session"
      case .library:
        if let library = self.library {
          return "\(type) · \(library)"
        }
        return type
    }
  }

  /// The signature split into the text in front of the name, the name, and the text after the
  /// name, so that the name can be emphasized. Without a signature, this is just the name.
  var signatureParts: (prefix: String, name: String, suffix: String) {
    guard let signature = self.signature else {
      return ("", self.name, "")
    }
    // The name follows the opening parentheses of the signature
    let start = signature.firstIndex(where: { $0 != "(" && $0 != "[" }) ?? signature.endIndex
    guard signature[start...].hasPrefix(self.name) else {
      return ("", signature, "")
    }
    let end = signature.index(start, offsetBy: self.name.count)
    return (String(signature[..<start]), self.name, String(signature[end...]))
  }
}

///
/// The completions of a name that is being typed.
///
struct LispCompletions: Equatable {

  /// The range of the partially typed name, which a completion replaces
  let range: NSRange

  /// The partially typed name
  let prefix: String

  /// The completions
  let items: [CompletionItem]

  /// The maximum number of completions
  static let maxItems = 60

  /// Merges the completions for `prefix`. `local` are completions of the program or the session,
  /// which come first, sorted by name; `documented` are the names of documented symbols starting
  /// with `prefix`, sorted. Each name is only listed once, and there are at most `maxItems`
  /// completions. `describe` returns the kind, the signature and the documentation of a
  /// documented symbol; it is only called for the completions that are returned. Bindings of a
  /// session are usually the documented library definitions, so their signature and
  /// documentation are taken from the library documentation if the kinds agree (the library
  /// documentation is preferred over documentation strings); definitions of a program are not
  /// completed like this since they rather replace a library definition.
  static func merge(prefix: String,
                    local: [CompletionItem],
                    documented: [String],
                    describe: (String) -> CompletionItem?) -> [CompletionItem] {
    var seen = Set<String>()
    var items: [CompletionItem] = []
    let sortedLocal = local.filter { $0.name.hasPrefix(prefix) }.sorted { $0.name < $1.name }
    for item in sortedLocal where items.count < Self.maxItems {
      if seen.insert(item.name).inserted {
        var item = item
        if item.source == .session,
           let description = describe(item.name),
           description.kind == item.kind {
          item.signature = item.signature ?? description.signature
          item.documentation = description.documentation ?? item.documentation
          item.type = item.type ?? description.type
          item.library = item.library ?? description.library
        }
        items.append(item)
      }
    }
    for name in documented where items.count < Self.maxItems {
      if name.hasPrefix(prefix) && seen.insert(name).inserted {
        items.append(describe(name) ?? CompletionItem(name: name, kind: .variable,
                                                       source: .library))
      }
    }
    return items
  }
}

extension Docstring {

  /// The text of a documentation string on one line, cut off after `limit` characters. The
  /// markup of a documentation string in Markdown is removed.
  static func summary(_ doc: String, limit: Int? = nil) -> String {
    let (markdown, content) = Self.content(doc)
    let text = collapsingWhitespace(markdown ? LaTeXMarkdownParser.standard.parse(content).string
                                             : content)
    if let limit = limit, text.count > limit {
      return String(text.prefix(limit)) + "…"
    }
    return text
  }
}

/// Returns `str` with sequences of white space replaced by a single space and without white
/// space at its ends.
func collapsingWhitespace(_ str: String) -> String {
  return str.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}
