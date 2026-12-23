//
//  ConsoleEditorTextViewDelegate.swift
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

import UIKit
import SwiftUI

final class ConsoleEditorTextViewDelegate: EditorTextViewDelegate {
  var calculatedHeight: Binding<CGFloat>
  
  init(text: Binding<String>,
       selectedRange: Binding<NSRange>,
       focused: Binding<Bool>,
       calculatedHeight: Binding<CGFloat>) {
    self.calculatedHeight = calculatedHeight
    super.init(text: text,
               selectedRange: selectedRange,
               focused: focused,
               lastSelectedRange: selectedRange.wrappedValue)
  }
  
  override public var highlightMatchingParen: Bool {
    return UserSettings.standard.consoleHighlightMatchingParen
  }
  
  override public func textViewDidChange(_ textView: UITextView) {
    (textView as? CodeEditorTextView)?.completionTextDidChange()
    doOnMainThreadAsync {
      self.text = textView.text ?? ""
      self.selectedRange = textView.selectedRange
      ConsoleEditor.recalculateHeight(textView: textView, result: self.calculatedHeight)
      guard textView.markedTextRange == nil else {
        return
      }
      self.lastSelectedRange = textView.selectedRange
    }
  }
  
  override public func textView(_ textView: UITextView,
                                shouldChangeTextIn range: NSRange,
                                replacementText text: String) -> Bool {
    if text == "\n" {
      let indent: String
      // Within a multi-line string literal, symbol or block comment, indentation would
      // become part of the literal
      guard UserSettings.standard.consoleAutoIndent,
            !TextFormatter.lexicalContext(before: range.location, in: textView).isMultiLine else {
        return true
      }
      indent = schemeIndent(textView.textStorage.string as NSString, range)
      if let replaceStart = textView.position(from: textView.beginningOfDocument,
                                              offset: range.location),
          let replaceEnd = textView.position(from: replaceStart, offset: range.length),
          let textRange = textView.textRange(from: replaceStart, to: replaceEnd) {
        // textView.undoManager?.beginUndoGrouping()
        textView.replace(textRange, withText: "\n" + indent)
        // textView.undoManager?.endUndoGrouping()
        return false
      }
      return true
    } else {
      return super.textView(textView, shouldChangeTextIn: range, replacementText: text)
    }
  }
}
