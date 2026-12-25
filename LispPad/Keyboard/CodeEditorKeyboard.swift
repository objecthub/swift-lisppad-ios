//
//  CodeEditorKeyboard.swift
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

import Foundation
import UIKit
import GameController

/// Identifies the individual keys that can appear on an extended code editor keyboard,
/// independent of whether they are rendered for iPad or iPhone.
enum KeyTag: Int {
  case dismissKeyboard
  case toggleKeyboard
  case plus
  case dash
  case times
  case quote
  case doubleQuote
  case parenLeft
  case parenRight
  case equals
  case question
  case exclamation
  case bracket
  case hash
  case backquote
  case underscore
  case indent
  case undent
  case comment
  case uncomment
  case cursorLeft
  case cursorRight
  case cursorUp
  case cursorDown
  case undo
  case redo
  case complete
}

/// An extended keyboard accessory for `CodeEditorTextView`, providing quick access to
/// characters and editing commands that are cumbersome to reach on the system keyboard.
/// `iPadKeyboard` and `iPhoneKeyboard` implement this protocol for their respective idioms;
/// use `makeCodeEditorKeyboard(console:editorType:)` to instantiate the right one.
protocol CodeEditorKeyboard: AnyObject {

  /// Set to true if this is a keyboard for the console
  var console: Bool { get }

  /// Keyboards are editor type-specific. This property defines for what type the current
  /// keyboard was set up.
  var editorType: FileExtensions.EditorType { get set }

  /// Installs or refreshes the keyboard accessory on `textView`.
  func setup(for textView: CodeEditorTextView)

  /// Switches between the default key set and the cursor navigation key set.
  func toggleKeyboard(for textView: CodeEditorTextView)
}

extension CodeEditorKeyboard {

  /// Should `textView` have an extended keyboard? If the extended keyboard is disabled for
  /// hardware keyboards, it is still used while the on-screen keyboard is shown: a hardware
  /// keyboard might not be in use even if it is connected, and the system sometimes reports one
  /// that does not exist, e.g. if the device is connected to Xcode.
  func shouldUseExtendedKeyboard(for textView: CodeEditorTextView) -> Bool {
    guard self.console ? UserSettings.standard.consoleExtendedKeyboard
                       : UserSettings.standard.extendedKeyboard else {
      return false
    }
    guard UserSettings.standard.disableExtendedKeyboard, GCKeyboard.coalesced != nil else {
      return true
    }
    guard let window = textView.window else {
      return false
    }
    return CompletionRoom.showsOnScreenKeyboard(in: window)
  }

  /// Removes the extended keyboard of `textView` by calling `remove`, unless it is needed again
  /// shortly after. While a keyboard is being shown, the system reports several frames, also
  /// ones that are not visible. Removing the keys and adding them right away again can result in
  /// keys which are not drawn, even though there is space reserved for them.
  func scheduleRemoval(for textView: CodeEditorTextView, remove: @escaping () -> Void) {
    guard textView.keysRemoval == nil else {
      return
    }
    let removal = DispatchWorkItem { [weak self, weak textView] in
      if let self, let textView {
        textView.keysRemoval = nil
        if !self.shouldUseExtendedKeyboard(for: textView) {
          remove()
        }
      }
    }
    textView.keysRemoval = removal
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: removal)
  }

  func cancelRemoval(for textView: CodeEditorTextView) {
    textView.keysRemoval?.cancel()
    textView.keysRemoval = nil
  }

  func currentEditorType(for textView: CodeEditorTextView) -> FileExtensions.EditorType {
    guard let currentEditorType = (textView.textStorage.delegate as? CodeEditorTextStorageDelegate)?
                                    .editorType else {
      return self.editorType
    }
    return currentEditorType
  }

  /// Enables or dims the Complete key, if the keyboard has one.
  func setCompleteKey(enabled: Bool, for textView: CodeEditorTextView) {
    var views: [UIView] = []
    if let accessory = textView.inputAccessoryView {
      views.append(accessory)
    }
    for group in textView.inputAssistantItem.trailingBarButtonGroups {
      views.append(contentsOf: group.barButtonItems.compactMap { $0.customView })
    }
    while let view = views.popLast() {
      if let button = view as? UIButton, button.tag == KeyTag.complete.rawValue {
        if button.isEnabled != enabled {
          button.isEnabled = enabled
          button.alpha = enabled ? 1.0 : 0.35
        }
      } else {
        views.append(contentsOf: view.subviews)
      }
    }
  }

  func styleButton(_ button: UIButton, to textView: CodeEditorTextView) -> UIButton {
    button.layer.borderWidth = 1.0 / UIScreen.main.scale
    button.layer.cornerRadius = 5
    button.layer.borderColor = UIColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1.0).cgColor
    button.addTarget(textView,
                     action: #selector(textView.keyboardButtonPressed(_:)),
                     for: .touchUpInside)
    return button
  }
}

///
/// Tells where the keys of the extended keyboard are on the screen if they are shown without the
/// on-screen keyboard, i.e. if a hardware keyboard is used.
///
/// In this case, neither the keyboard notifications nor the layout guide of the keyboard are
/// reliable. The keyboard is reported to be hidden while the keys are still shown, the reported
/// frame can be the one of the hidden on-screen keyboard, it can be empty, or, for the floating
/// shortcuts bar of iPads, it might not include the space below the bar. For this reason, the
/// keys themselves are located.
///
enum ExtendedKeys {

  /// Posted when keys are added to a window or removed from it. There might not be a keyboard
  /// notification for this, e.g. if the app is launched with a hardware keyboard connected.
  static let changed = Notification.Name("ExtendedKeys.changed")

  /// The space between the top of the shortcuts bar of an iPad and its keys
  private static let barMargin = CGFloat(4)

  /// The keys are at the bottom of a window if there is at most this much space below them, in
  /// addition to the bottom safe area
  private static let maxBottomSpace = CGFloat(16)

  /// If the keyboard is reported to begin at least this much above the keys, the on-screen
  /// keyboard is shown and the user is dragging it down
  private static let minKeyboardHeight = CGFloat(120)

  /// All text views which might show an extended keyboard
  private static let textViews = NSHashTable<CodeEditorTextView>.weakObjects()

  static func register(_ textView: CodeEditorTextView) {
    Self.textViews.add(textView)
  }

  /// Returns the top edge of the keys in the coordinates of `window` if they are at the bottom
  /// of the window. The result is `nil` if there are no keys or if the on-screen keyboard is
  /// below them.
  static func topWithoutKeyboard(in window: UIWindow) -> CGFloat? {
    guard let textView = Self.textViews.allObjects.first(where: {
                           $0.isFirstResponder && $0.window === window }) else {
      return nil
    }
    if let accessory = textView.inputAccessoryView {
      return Self.frame(of: accessory, atBottomOf: window)?.minY
    }
    let assistant = textView.inputAssistantItem
    for group in assistant.leadingBarButtonGroups + assistant.trailingBarButtonGroups {
      for case let row? in group.barButtonItems.map(\.customView) {
        if let frame = Self.frame(of: row, atBottomOf: window) {
          return frame.minY - Self.barMargin
        }
      }
    }
    return nil
  }

  /// Returns how much the keys cover of a view with the bottom edge `bottom` in window
  /// coordinates, or `nil` if the keys are not at the bottom of the window.
  static func coveredHeight(bottom: CGFloat) -> CGFloat? {
    guard let window = Self.textViews.allObjects.first(where: { $0.isFirstResponder })?.window,
          let top = Self.topWithoutKeyboard(in: window) else {
      return nil
    }
    return max(0, bottom - top)
  }

  private static func frame(of view: UIView, atBottomOf window: UIWindow) -> CGRect? {
    guard let keysWindow = view.window, !view.isHidden else {
      return nil
    }
    let frame = window.convert(view.convert(view.bounds, to: keysWindow), from: keysWindow)
    let space = window.bounds.maxY - frame.maxY
    guard frame.width > 0, frame.height > 0, space > -1.0,
          space <= window.safeAreaInsets.bottom + Self.maxBottomSpace else {
      return nil
    }
    if CompletionRoom.keyboardCoversBottom(of: window),
       let keyboard = CompletionRoom.shared.keyboardFrame,
       window.convert(keyboard, from: window.screen.coordinateSpace).minY <
         frame.minY - Self.minKeyboardHeight {
      return nil
    }
    return frame
  }
}

/// Creates the `CodeEditorKeyboard` implementation appropriate for the current device idiom.
func makeCodeEditorKeyboard(console: Bool,
                         editorType: FileExtensions.EditorType) -> CodeEditorKeyboard {
  if UIDevice.current.userInterfaceIdiom == .pad {
    return iPadKeyboard(console: console, editorType: editorType)
  } else {
    return iPhoneKeyboard(console: console, editorType: editorType)
  }
}
