//
//  DefinitionHelpTests.swift
//  LispPadTests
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

import Testing
import UIKit
import MarkdownKit
@testable import LispPad

/// Quick help for the definitions of a program and the bindings of a session that have a
/// documentation string
@MainActor
struct DefinitionHelpTests {

  static let docManager = DocumentationManager()

  private func definitions(_ text: String) -> [String] {
    return SchemeDefinitionScanner.definitions(in: text as NSString).map { definition in
      "\(definition.name):\(definition.kind.rawValue)" +
        (definition.signature.map { ":" + $0 } ?? "")
    }
  }

  private func makeTextView(_ text: String,
                            console: Bool = false,
                            editorType: FileExtensions.EditorType = .scheme) -> CodeEditorTextView {
    let textView = CodeEditorTextView(frame: CGRect(x: 0, y: 0, width: 600, height: 400),
                                      console: console,
                                      editorType: editorType,
                                      docManager: Self.docManager)
    textView.textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: text)
    return textView
  }

  /// The documentation of `name` with the quick help for `definition` as plain text
  private func documentation(for name: String, definition: DefinitionHelp?) -> String? {
    return Self.docManager.documentation(for: name, definition: definition)?.string
  }

  @Test func scanDefinitions() {
    #expect(definitions("(define x 1) (define (square x) (* x x))") ==
            ["x:variable", "square:procedure:(square x)"])
    #expect(definitions("(define add (lambda (a b) (+ a b)))") == ["add:procedure:(add a b)"])
    #expect(definitions("(define-syntax swap! (syntax-rules () ((_ a b) 1)))") ==
            ["swap!:syntax"])
    #expect(definitions("(define-record-type <point> (make-point x y) point? (x point-x))") ==
            ["<point>:type", "make-point:constructor:(make-point x y)",
             "point?:procedure:(point? obj)", "point-x:procedure:(point-x point)"])
    #expect(definitions("(define (outer) (define inner 1) inner) (begin (define a 1))") ==
            ["outer:procedure:(outer)", "a:variable"])
    #expect(definitions("; (define c 1)\n\"(define s 1)\" #| (define b 1) |# (define d 1)") ==
            ["d:variable"])
  }

  @Test func scanDocumentationStrings() {
    let definitions = SchemeDefinitionScanner.definitions(in: """
      (define (square x)
        "Returns the square of `x`,
         i.e. \\"x * x\\"."
        (* x x))
      (define (greeting) "Hello")
      (define cube (lambda (x) "Returns x^3" (* x x x)))
      (define text "Not documentation")
      (define (f x) "" x)
      (define (g x) "~   " x)
      """ as NSString)
    #expect(definitions.map(\.name) == ["square", "greeting", "cube", "text", "f", "g"])
    #expect(definitions.map(\.documentation) ==
            ["Returns the square of `x`,\ni.e. \"x * x\".", nil, "Returns x^3", nil, nil, nil])
  }

  @Test func docstrings() {
    for doc in ["", " ", "~", "~    ", "               ", " ~ \n  ", "\n\t"] {
      #expect(!Docstring.hasContent(doc), "\(doc.debugDescription)")
      #expect(Docstring.normalized(doc) == nil, "\(doc.debugDescription)")
    }
    #expect(Docstring.hasContent("~x"))
    #expect(Docstring.hasContent("~~"))
    #expect(Docstring.normalized("  Does f.\n     - a\n       b\n  ") == "Does f.\n- a\n  b")
    #expect(Docstring.content("~ Uses *Markdown*.") == (true, "Uses *Markdown*."))
    #expect(Docstring.content("Plain *text*.") == (false, "Plain *text*."))
  }

  @Test func programQuickHelp() {
    let textView = makeTextView("""
      (define (foo n) "Increment `n`" (+ n 1))
      (define (car x) x)

      (define (bar) "  ")
      (define (baz)
        "Returns 1"
        1)
      (foo
      """)
    #expect(textView.definitionHelp(for: "foo") ==
            DefinitionHelp(name: "foo", kind: .procedure, signature: "(foo n)",
                           documentation: "Increment `n`",
                           origin: "Defined in this program, line 1"))
    #expect(textView.definitionHelp(for: "baz")?.origin == "Defined in this program, line 5")
    // Definitions without documentation string have no quick help
    #expect(textView.definitionHelp(for: "car") == nil)
    #expect(textView.definitionHelp(for: "bar") == nil)
    #expect(textView.definitionHelp(for: "no-such-name") == nil)
    // Only Scheme programs have definitions
    let markdown = makeTextView("(define (foo n) \"Increment n\" n)", editorType: .markdown)
    #expect(markdown.definitionHelp(for: "foo") == nil)
  }

  @Test func programDefinitionsAreCached() {
    let textView = makeTextView("(define (foo) \"Foo\" 1)")
    #expect(textView.programDefinitions().map(\.name) == ["foo"])
    let generation = textView.textStorageDelegate.textGeneration
    // Attributes do not change the text
    textView.textStorage.addAttribute(.foregroundColor, value: UIColor.red,
                                      range: NSRange(location: 0, length: 3))
    #expect(textView.textStorageDelegate.textGeneration == generation)
    textView.textStorage.replaceCharacters(in: NSRange(location: textView.textStorage.length,
                                                       length: 0),
                                           with: "\n(define (bar) \"Bar\" 2)")
    #expect(textView.textStorageDelegate.textGeneration != generation)
    #expect(textView.programDefinitions().map(\.name) == ["foo", "bar"])
    #expect(textView.definitionHelp(for: "bar")?.origin == "Defined in this program, line 2")
  }

  @Test func sessionQuickHelp() {
    let textView = makeTextView("(foo", console: true)
    // Without session, a console has no quick help for definitions, even in its own text
    #expect(textView.definitionHelp(for: "foo") == nil)
    textView.externalDefinitionHelp = { name in
      guard name != "bar" else {
        return nil
      }
      return DefinitionHelp(name: name, kind: .procedure, signature: nil,
                            documentation: name.hasPrefix("c") ? nil : "Increment n",
                            origin: "Bound in this session")
    }
    #expect(textView.definitionHelp(for: "foo")?.documentation == "Increment n")
    #expect(textView.definitionHelp(for: "cat") == nil)
    #expect(textView.definitionHelp(for: "bar") == nil)
  }

  @Test func quickHelpDocumentation() {
    let help = DefinitionHelp(name: "my-foo", kind: .procedure, signature: "(my-foo n)",
                              documentation: """
                                Returns *n* + 1
                                for <n>.

                                Examples:
                                  (my-foo 1)
                                """,
                              origin: "Defined in this program, line 3")
    guard case .some(.document(let blocks)) =
            Self.docManager.documentation(for: "my-foo", definition: help) else {
      Issue.record("no documentation")
      return
    }
    #expect(blocks.map(\.string) == ["Defined in this program, line 3procedure", "(my-foo n)",
                                     "Returns *n* + 1 for <n>.", "Examples: (my-foo 1)"])
    // The lines of a paragraph flow together; indented lines start on a new line
    func lineBreaks(_ block: Block) -> [Bool] {
      guard case .paragraph(let text) = block else {
        return []
      }
      return text.compactMap { fragment in
        switch fragment {
          case .softLineBreak:
            return false
          case .hardLineBreak:
            return true
          default:
            return nil
        }
      }
    }
    #expect(blocks.count == 4)
    #expect(lineBreaks(blocks[2]) == [false])
    #expect(lineBreaks(blocks[3]) == [true])
    // Documentation strings in Markdown are parsed
    let markdown = DefinitionHelp(name: "my-foo", kind: .procedure, signature: nil,
                                  documentation: "~Increments *n*.\n\nReturns `(+ n 1)`.",
                                  origin: "Bound in this session")
    #expect(documentation(for: "my-foo", definition: markdown) ==
            "Bound in this sessionprocedure\nIncrements n.\nReturns (+ n 1).")
    // Undocumented names without quick help have no documentation
    #expect(documentation(for: "my-foo", definition: nil) == nil)
  }

  @Test func quickHelpComesBeforeLibraryDocumentation() async throws {
    var waited = 0
    while !Self.docManager.initialized && waited < 100 {
      try await Task.sleep(for: .milliseconds(100))
      waited += 1
    }
    let library = try #require(documentation(for: "car", definition: nil))
    let help = DefinitionHelp(name: "car", kind: .procedure, signature: "(car x)",
                              documentation: "My own car.",
                              origin: "Defined in this program, line 3")
    let text = try #require(documentation(for: "car", definition: help))
    #expect(text.hasPrefix("Defined in this program, line 3procedure\n(car x)\nMy own car.\n"))
    #expect(text.hasSuffix(library))
  }
}
