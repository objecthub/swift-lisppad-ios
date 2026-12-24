//
//  ConsoleEditor.swift
//  LispPad
//
//  Created by Matthias Zenger on 19/06/2021.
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

import SwiftUI
import UIKit
import MarkdownKit

struct ConsoleEditor: UIViewRepresentable {
  typealias Coordinator = ConsoleEditorTextViewDelegate
  
  @State var editorType: FileExtensions.EditorType = .scheme

  @EnvironmentObject var docManager: DocumentationManager
  @EnvironmentObject var settings: UserSettings
  
  @Binding var text: String
  @Binding var selectedRange: NSRange
  @Binding var focused: Bool
  @Binding var calculatedHeight: CGFloat
  /// The height of the completion strip shown above the keyboard, or 0 if it is hidden
  @Binding var completionStripHeight: CGFloat
  @Binding var update: ((CodeEditorTextView) -> Void)?
  @ObservedObject var keyboardObserver: KeyboardObserver
  /// Returns the quick help for a binding of the session
  let definitionHelp: (String) -> DefinitionHelp?
  /// Returns the completions of a name from the bindings of the session
  let sessionCompletions: (String) -> [CompletionItem]
  /// Is a command being entered? Otherwise, a program is running, which might read the input,
  /// and names are not completed.
  let entersCommand: Bool
  let allowsHitTesting: Bool
  let defineAction: ((Block) -> Void)?
  let returnAction: (() -> Bool)?
  let customReturn: () -> Bool
  
  static let verticalInset: CGFloat = 8

  /// Height of the field holding exactly one line. Derived from the font alone, so it
  /// can't be skewed by transient layout passes or by multi-line text in the field.
  static func singleLineHeight(font: UIFont) -> CGFloat {
    return ceil(font.lineHeight) + 2 * Self.verticalInset
  }

  public func makeCoordinator() -> Coordinator {
    return ConsoleEditorTextViewDelegate(text: _text,
                                         selectedRange: $selectedRange,
                                         focused: $focused,
                                         calculatedHeight: _calculatedHeight)
  }
  
  public func makeUIView(context: Context) -> CodeEditorTextView {
    let textView = CodeEditorTextView(frame: CGRect(x: 0,
                                                    y: 0,
                                                    width: 100000,
                                                    height: 1000000),
                                      console: true,
                                      editorType: self.editorType,
                                      docManager: self.docManager,
                                      defineAction: self.defineAction,
                                      returnAction: self.returnAction,
                                      customReturn: self.customReturn)
    textView.delegate = context.coordinator
    textView.externalDefinitionHelp = self.definitionHelp
    textView.externalCompletions = self.sessionCompletions
    textView.completionsEnabled = self.entersCommand
    textView.onCompletionStripChange = {
      [completionStripHeight = self.$completionStripHeight] height, withKeyboard in
      if withKeyboard {
        // The input line moves down together with the keyboard
        withAnimation(ConsoleView.keyboardHideAnimation) {
          completionStripHeight.wrappedValue = height
        }
      } else {
        completionStripHeight.wrappedValue = height
      }
    }
    textView.showLineNumbers = false
    textView.highlightCurrentLine = false
    textView.isScrollEnabled = false
    textView.isEditable = true
    textView.isSelectable = true
    textView.isUserInteractionEnabled = true
    textView.allowsHitTesting = self.allowsHitTesting
    textView.contentInsetAdjustmentBehavior = .automatic
    textView.textContainerInset = UIEdgeInsets(top: Self.verticalInset, left: 0,
                                               bottom: Self.verticalInset, right: 0)
    textView.keyboardDismissMode = // UIDevice.current.userInterfaceIdiom == .pad ? .none :
                                   .interactive
    textView.smartQuotesType = .no
    textView.smartDashesType = .no
    textView.smartInsertDeleteType = .no
    textView.textAlignment = .left
    textView.keyboardType = .default
    textView.autocapitalizationType = .none
    textView.autocorrectionType = .no
    textView.spellCheckingType = .no
    if #available(iOS 18.0, *) {
      textView.writingToolsBehavior = .none
    }
    textView.font = self.settings.inputFont
    textView.textColor = UIColor(named: "CodeEditorTextColor")
    textView.backgroundColor = .clear
    let textInputTraits = textView.value(forKey: "textInputTraits") as? NSObject
    textInputTraits?.setValue(textView.tintColor, forKey: "insertionPointColor")
    textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    textView.becomeFirstResponder()
    textView.text = self.text
    textView.selectedRange = self.selectedRange
    return textView
  }

  public func updateUIView(_ textView: CodeEditorTextView, context: Context) {
    textView.keyboard.setup(for: textView)
    textView.externalDefinitionHelp = self.definitionHelp
    textView.externalCompletions = self.sessionCompletions
    textView.completionsEnabled = self.entersCommand
    if textView.allowsHitTesting != self.allowsHitTesting {
      textView.allowsHitTesting = self.allowsHitTesting
    }
    if textView.font != self.settings.inputFont {
      textView.font = self.settings.inputFont
    }
    if textView.text != self.text {
      // The new text takes over the attributes of the old one. Without this, the highlighting
      // of a matching parenthesis would stick if the text is replaced while it is shown, e.g.
      // by submitting a command right after typing a closing parenthesis.
      textView.textStorage.removeAttribute(.backgroundColor,
        range: NSRange(location: 0, length: textView.textStorage.length))
      textView.typingAttributes[.backgroundColor] = nil
      textView.text = self.text
      // The delegate is not told about this change, e.g. after a command was submitted
      textView.completionTextDidChange()
    }
    if textView.selectedRange != self.selectedRange {
      textView.selectedRange = self.selectedRange
    }
    // Highlight the whole text again only once per change of the highlighting settings
    if textView.syntaxHighlightingUpdate != self.settings.syntaxHighlightingUpdate {
      textView.textStorageDelegate.highlight(textView.textStorage)
      textView.syntaxHighlightingUpdate = self.settings.syntaxHighlightingUpdate
    }
    if let update = self.update {
      DispatchQueue.main.async {
        if self.update != nil {
          self.update = nil
          update(textView)
        }
      }
    }
    ConsoleEditor.recalculateHeight(textView: textView, result: self._calculatedHeight)
  }
  
  static func consoleHight(textView: UITextView) -> (CGFloat, Bool) {
    let newSize = textView.sizeThatFits(CGSize(width: textView.frame.size.width,
                                               height: CGFloat.greatestFiniteMagnitude))
    let heightMax: CGFloat
    if let currentOrigin = textView.superview?.convert(textView.frame.origin, to: nil) {
      heightMax = (currentOrigin.y + textView.frame.height) * 0.5
    } else {
      heightMax = 240
    }
    return newSize.height > heightMax ? (heightMax, true) : (newSize.height, false)
  }
  
  static func recalculateHeight(textView: UITextView, result: Binding<CGFloat>) {
    let (height, scrollEnabled) = Self.consoleHight(textView: textView)
    if result.wrappedValue != height {
      DispatchQueue.main.async {
        textView.isScrollEnabled = scrollEnabled
        result.wrappedValue = height
      }
    }
  }
}
