//
//  iPadKeyboard.swift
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

/// `CodeEditorKeyboard` implementation for iPad, rendering keys as part of the shortcuts bar
/// of the system keyboard, via the text view's input assistant item. The bar consists of two
/// halves and the system never uses more than one half for the keys on one side, even if there
/// is nothing on the other side. For this reason, the keys are spread over both halves.
final class iPadKeyboard: CodeEditorKeyboard {

  /// The keys shown on the two sides of the shortcuts bar
  private struct Keys {
    let leading: [UIButton]
    let trailing: [UIButton]
  }

  /// On screens that are at least this wide, there is space for more keys. This is the case for
  /// iPads in landscape and for large iPads also in portrait.
  static let wideWidth = CGFloat(1000)

  static let buttonSpace = CGFloat(8)
  static let buttonWidth = CGFloat(44)
  static let buttonHeight = CGFloat(40)
  static let darkButtonHeight = CGFloat(32)
  static let barHeight = CGFloat(44)

  let console: Bool
  var editorType: FileExtensions.EditorType

  /// Tracks whether cursor navigation keys are currently visible
  private var showingCursorKeys: Bool = false

  /// Were the keys set up for a wide screen?
  private var isWide: Bool = false

  init(console: Bool, editorType: FileExtensions.EditorType) {
    self.console = console
    self.editorType = editorType
  }

  func setup(for textView: CodeEditorTextView) {
    if self.shouldUseExtendedKeyboard(for: textView) {
      self.cancelRemoval(for: textView)
      let currentEditorType = self.currentEditorType(for: textView)
      // The shortcuts bar is as wide as the screen, even if the window is smaller
      let screen = textView.window?.screen ?? UIScreen.main
      let isWide = screen.bounds.width >= Self.wideWidth
      if !self.isInstalled(for: textView) ||
         currentEditorType != self.editorType ||
         isWide != self.isWide {
        self.editorType = currentEditorType
        self.isWide = isWide
        self.install(self.keys(for: textView), for: textView)
      }
    } else if self.isInstalled(for: textView) {
      self.scheduleRemoval(for: textView) { [weak self, weak textView] in
        if let self, let textView {
          self.install(nil, for: textView)
        }
      }
    }
  }

  func toggleKeyboard(for textView: CodeEditorTextView) {
    self.showingCursorKeys.toggle()
    if self.isInstalled(for: textView) {
      self.install(self.keys(for: textView), for: textView)
    }
  }

  /// Is `group` a group of keys of this keyboard, as opposed to a group of the system, e.g. for
  /// undo and redo?
  private func isKeyGroup(_ group: UIBarButtonItemGroup) -> Bool {
    return group.barButtonItems.contains { $0.customView is KeyRow }
  }

  private func isInstalled(for textView: CodeEditorTextView) -> Bool {
    return textView.inputAssistantItem.trailingBarButtonGroups.contains(where: self.isKeyGroup)
  }

  /// Replaces the keys in the shortcuts bar with the given ones. The groups of the system are
  /// kept.
  private func install(_ keys: Keys?, for textView: CodeEditorTextView) {
    let assistant = textView.inputAssistantItem
    var leading = assistant.leadingBarButtonGroups.filter { !self.isKeyGroup($0) }
    var trailing = assistant.trailingBarButtonGroups.filter { !self.isKeyGroup($0) }
    if let keys {
      leading.append(self.group(KeyRow(keys.leading, alignTrailing: false)))
      trailing.append(self.group(KeyRow(keys.trailing, alignTrailing: true)))
    }
    assistant.leadingBarButtonGroups = leading
    assistant.trailingBarButtonGroups = trailing
    textView.reloadInputViews()
  }

  private func group(_ row: KeyRow) -> UIBarButtonItemGroup {
    return UIBarButtonItemGroup(barButtonItems: [UIBarButtonItem(customView: row)],
                                representativeItem: nil)
  }

  private func keys(for textView: CodeEditorTextView) -> Keys {
    let cursorNav = self.iconButton(self.showingCursorKeys ? "arrow.up.arrow.down.circle.fill"
                                                           : "arrow.up.arrow.down.circle",
                                    pressed: self.showingCursorKeys
                                               ? "arrow.up.arrow.down.circle"
                                               : "arrow.up.arrow.down.circle.fill",
                                    dark: true,
                                    tag: .toggleKeyboard,
                                    to: textView)
    if self.showingCursorKeys {
      let indent = self.iconButton("increase.indent", tag: .indent, to: textView)
      let undent = self.iconButton("decrease.indent", tag: .undent, to: textView)
      let cursorLeft = self.textButton("←", tag: .cursorLeft, to: textView)
      let cursorRight = self.textButton("→", tag: .cursorRight, to: textView)
      let cursorUp = self.textButton("↑", tag: .cursorUp, to: textView)
      let cursorDown = self.textButton("↓", tag: .cursorDown, to: textView)
      if self.editorType == .scheme {
        let comment = self.iconButton("text.bubble", tag: .comment, to: textView)
        let uncomment = self.iconButton("bubble.left", tag: .uncomment, to: textView)
        let complete = self.iconButton("arrow.right.to.line", tag: .complete, to: textView)
        return Keys(leading: [indent, undent, comment, uncomment],
                    trailing: [cursorLeft, cursorRight, cursorUp, cursorDown,
                               complete, cursorNav])
      } else {
        return Keys(leading: [indent, undent],
                    trailing: [cursorLeft, cursorRight, cursorUp, cursorDown, cursorNav])
      }
    } else {
      let plus = self.textButton("+", tag: .plus, to: textView)
      let dash = self.textButton("–", tag: .dash, to: textView)
      let times = self.textButton("*", tag: .times, to: textView)
      let doubleQuote = self.textButton("\"", tag: .doubleQuote, to: textView)
      let parenLeft = self.textButton("(", tag: .parenLeft, to: textView)
      let parenRight = self.textButton(")", tag: .parenRight, to: textView)
      if self.editorType == .scheme {
        let quote = self.textButton("'", tag: .quote, to: textView)
        let equals = self.textButton("=", tag: .equals, to: textView)
        let question = self.textButton("?", tag: .question, to: textView)
        let complete = self.iconButton("arrow.right.to.line", tag: .complete, to: textView)
        let hash = self.textButton("#", tag: .hash, to: textView)
        return Keys(leading: [plus, dash, times, equals] + (self.isWide ? [hash] : []),
                    trailing: [quote, doubleQuote, parenLeft, parenRight,
                               question, complete, cursorNav])
      } else {
        let hash = self.textButton("#", tag: .hash, to: textView)
        let underscore = self.textButton("_", tag: .underscore, to: textView)
        let backquote = self.textButton("`", tag: .backquote, to: textView)
        return Keys(leading: [hash, plus, dash, underscore],
                    trailing: [times, backquote, doubleQuote, parenLeft, parenRight, cursorNav])
      }
    }
  }

  private func textButton(_ title: String,
                          tag: KeyTag,
                          to textView: CodeEditorTextView) -> UIButton {
    let button = UIButton(type: .roundedRect)
    button.setTitle(title, for: .normal)
    button.setTitleColor(.label, for: .normal)
    button.setTitleColor(UIColor(named: "KeyHighlightColor"), for: .highlighted)
    button.backgroundColor = UIColor(named: "PadKeyColor")
    button.titleLabel?.font = .systemFont(ofSize: 15)
    return self.key(button, height: Self.buttonHeight, tag: tag, to: textView)
  }

  /// Returns a key showing a symbol. The symbol of a dark key is larger, but the key itself is
  /// less high.
  private func iconButton(_ name: String,
                          pressed hl: String? = nil,
                          dark: Bool = false,
                          tag: KeyTag,
                          to textView: CodeEditorTextView) -> UIButton {
    let config = dark ? nil : UIImage.SymbolConfiguration(pointSize: 15,
                                                          weight: .regular,
                                                          scale: .default)
    let button = UIButton(type: .roundedRect)
    button.setImage(UIImage(systemName: name, withConfiguration: config), for: .normal)
    if let hl {
      button.setImage(UIImage(systemName: hl, withConfiguration: config), for: .highlighted)
    }
    button.tintColor = .label
    button.backgroundColor = UIColor(named: dark ? "PadDarkKeyColor" : "PadKeyColor")
    return self.key(button,
                    height: dark ? Self.darkButtonHeight : Self.buttonHeight,
                    tag: tag,
                    to: textView)
  }

  private func key(_ button: UIButton,
                   height: CGFloat,
                   tag: KeyTag,
                   to textView: CodeEditorTextView) -> UIButton {
    button.tag = tag.rawValue
    button.translatesAutoresizingMaskIntoConstraints = false
    button.heightAnchor.constraint(equalToConstant: height).isActive = true
    return self.styleButton(button, to: textView)
  }

  /// A row of keys of the same width. The keys get narrower if there is not enough space.
  private final class KeyRow: UIView {

    private let numKeys: Int

    init(_ keys: [UIButton], alignTrailing: Bool) {
      self.numKeys = keys.count
      super.init(frame: .zero)
      self.translatesAutoresizingMaskIntoConstraints = false
      let stack = UIStackView(arrangedSubviews: keys)
      stack.axis = .horizontal
      stack.alignment = .center
      stack.distribution = .fillEqually
      stack.spacing = iPadKeyboard.buttonSpace
      stack.translatesAutoresizingMaskIntoConstraints = false
      self.addSubview(stack)
      let width = stack.widthAnchor.constraint(equalToConstant: self.keysWidth)
      width.priority = .defaultHigh
      NSLayoutConstraint.activate([
        width,
        stack.centerYAnchor.constraint(equalTo: self.centerYAnchor),
        alignTrailing ? stack.trailingAnchor.constraint(equalTo: self.trailingAnchor)
                      : stack.leadingAnchor.constraint(equalTo: self.leadingAnchor),
        stack.widthAnchor.constraint(lessThanOrEqualTo: self.widthAnchor)
      ])
    }

    required init?(coder: NSCoder) {
      fatalError("KeyRow.init(coder:) not implemented")
    }

    /// The width of the row if there is enough space
    private var keysWidth: CGFloat {
      return CGFloat(self.numKeys) * (iPadKeyboard.buttonWidth + iPadKeyboard.buttonSpace) -
             iPadKeyboard.buttonSpace
    }

    override var intrinsicContentSize: CGSize {
      return CGSize(width: self.keysWidth, height: iPadKeyboard.barHeight)
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      NotificationCenter.default.post(name: ExtendedKeys.changed, object: nil)
    }
  }
}
