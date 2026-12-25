//
//  iPhoneKeyboard.swift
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

/// `CodeEditorKeyboard` implementation for iPhone, rendering keys as a horizontal
/// `UIStackView` installed as the text view's `inputAccessoryView`.
final class iPhoneKeyboard: CodeEditorKeyboard {

  /// The width of the iPhone 18 Pro in portrait: narrower keyboards have fewer keys
  static let mediumWidth = CGFloat(402)

  /// The width of the folded iPhone Duo in portrait: keyboards that are at least this wide
  /// have all keys
  static let largeWidth = CGFloat(466)

  /// The view above the system keyboard showing the keys
  private final class AccessoryView: UIInputView {

    /// Called when the width available for keys changes, e.g. after rotating or unfolding the
    /// device
    var onWidthChange: ((CGFloat) -> Void)? = nil

    /// The width for which the keys were laid out
    var keysWidth: CGFloat = 0

    /// The constraints for the leading and trailing edges of the keys
    var leading: NSLayoutConstraint? = nil
    var trailing: NSLayoutConstraint? = nil

    override func layoutSubviews() {
      // In landscape, the camera of an iPhone would cover keys. The safe area is the same on
      // both sides then. If there is only one on one side, like for an unfolded iPhone Duo, the
      // camera is in a corner at the top and does not get in the way of the keyboard.
      let inset = min(self.safeAreaInsets.left, self.safeAreaInsets.right)
      self.leading?.constant = inset
      self.trailing?.constant = -inset
      let width = self.bounds.width - 2 * inset
      if width > 0 && width != self.keysWidth {
        self.keysWidth = width
        self.onWidthChange?(width)
      }
      super.layoutSubviews()
    }

    override func safeAreaInsetsDidChange() {
      super.safeAreaInsetsDidChange()
      self.setNeedsLayout()
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      NotificationCenter.default.post(name: ExtendedKeys.changed, object: nil)
    }
  }

  static let buttonSpace = CGFloat(5)
  static let buttonWidth = CGFloat(31)

  /// The space between keys and the width of keys if the regular ones do not fit on the screen
  static let compactButtonSpace = CGFloat(4)
  static let compactButtonWidth = CGFloat(29)

  /// How far the accessory bar's glass background extends below the button row, into the
  /// otherwise-unblurred seam above the system keyboard's own (top-rounded) glass background.
  static let backgroundBleed = CGFloat(20)

  let console: Bool
  var editorType: FileExtensions.EditorType

  /// Tracks whether cursor navigation keys are currently visible
  private var showingCursorKeys: Bool = false

  /// The iPhone accessory view is created once per keyboard and reused for every toggle/editor
  /// type change; swapping in a brand-new `UIInputView` on every update confuses the system's
  /// self-sizing accessory view transition (iOS 27 briefly reserves the old view's height,
  /// leaving a visible gap above the new content). This is also why `allowsSelfSizing` is left
  /// off below: our accessory view's height never actually changes (only its button row does),
  /// so there is nothing to negotiate, and opting into self-sizing negotiation is what causes
  /// iOS to (sometimes) reserve the outgoing accessory view's height a second time when first
  /// responder moves to a *different* text view whose own accessory view has the same height.
  private var accessoryView: AccessoryView?
  private var accessoryStack: UIStackView?

  /// The text views that were set up with an extended keyboard
  private static let textViews = NSHashTable<CodeEditorTextView>.weakObjects()

  init(console: Bool, editorType: FileExtensions.EditorType) {
    self.console = console
    self.editorType = editorType
  }

  /// Returns the height of the extended keyboard if the user is dragging the keyboard down,
  /// and 0 otherwise. `bottom` is the bottom edge, in window coordinates, of a view that avoids
  /// the keyboard. The end of a drag only counts once this edge has moved to where it belongs
  /// with the keyboard shown or hidden: there can be layout passes in between.
  ///
  /// While the keyboard is being dragged, the system does not include the accessory view in the
  /// area covered by the keyboard: views avoiding the keyboard end up behind it. There are no
  /// keyboard notifications before the keyboard is released, so that the last known frame is
  /// the one from before the drag.
  static func heightWhileDragged(bottom: CGFloat) -> CGFloat {
    guard let textView = Self.textViews.allObjects.first(where: { $0.isFirstResponder }),
          let window = textView.window,
          let accessory = textView.inputAccessoryView, accessory.window != nil,
          CompletionRoom.keyboardCoversBottom(of: window),
          let keyboardTop = CompletionRoom.keyboardTop(in: window),
          bottom > keyboardTop + 1.0 else {
      Self.keyboardWasDragged = false
      return 0.0
    }
    if Self.isDraggingKeyboard(in: window) {
      Self.keyboardWasDragged = true
    } else if Self.keyboardWasDragged {
      let hiddenInset = max(window.safeAreaInsets.bottom, accessory.bounds.height)
      Self.keyboardWasDragged = bottom < window.bounds.maxY - hiddenInset - 1.0
    }
    return Self.keyboardWasDragged ? accessory.bounds.height : 0.0
  }

  /// Is the keyboard still where the user has dragged it to?
  private static var keyboardWasDragged = false

  /// Returns how much too high the system places the bottom edge of a view that avoids the
  /// keyboard while the keyboard is being hidden. `bottom` is this edge in window coordinates.
  ///
  /// Until the keyboard is gone, the system reserves the height of the accessory view at the
  /// bottom of the window, instead of just the bottom safe area.
  static func excessInsetWhileHiding(bottom: CGFloat) -> CGFloat {
    guard let textView = Self.textViews.allObjects.first(where: {
                           $0.window != nil && $0.inputAccessoryView != nil }),
          let window = textView.window,
          let accessory = textView.inputAccessoryView,
          abs(window.bounds.maxY - accessory.bounds.height - bottom) < 1.0 else {
      return 0.0
    }
    return max(0.0, window.bounds.maxY - window.safeAreaInsets.bottom - bottom)
  }

  /// Posted when the finger that was dragging the keyboard is lifted
  static let dragEnded = Notification.Name("iPhoneKeyboard.dragEnded")

  /// The scroll view with which the keyboard was dragged last
  private static weak var draggingScrollView: UIScrollView? = nil {
    didSet {
      if self.draggingScrollView !== oldValue {
        let action = #selector(DragObserver.panned(_:))
        oldValue?.panGestureRecognizer.removeTarget(DragObserver.shared, action: action)
        self.draggingScrollView?.panGestureRecognizer.addTarget(DragObserver.shared, action: action)
      }
    }
  }

  /// Notices the end of a drag
  private final class DragObserver: NSObject {
    static let shared = DragObserver()

    @objc func panned(_ recognizer: UIPanGestureRecognizer) {
      switch recognizer.state {
        case .ended, .cancelled, .failed:
          NotificationCenter.default.post(name: iPhoneKeyboard.dragEnded, object: nil)
        default:
          break
      }
    }
  }

  /// Is there a finger dragging a scroll view that dismisses the keyboard interactively? This
  /// tells apart a drag from the keyboard being hidden: when it is hidden, views avoiding the
  /// keyboard move before there is a notification.
  static func isDraggingKeyboard(in window: UIWindow) -> Bool {
    func isDragging(_ scrollView: UIScrollView) -> Bool {
      let state = scrollView.panGestureRecognizer.state
      let mode = scrollView.keyboardDismissMode
      return (mode == .interactive || mode == .interactiveWithAccessory) &&
             (state == .began || state == .changed)
    }
    if let scrollView = Self.draggingScrollView, isDragging(scrollView) {
      return true
    }
    var views: [UIView] = [window]
    while let view = views.popLast() {
      if let scrollView = view as? UIScrollView, isDragging(scrollView) {
        Self.draggingScrollView = scrollView
        return true
      }
      views.append(contentsOf: view.subviews)
    }
    return false
  }

  func setup(for textView: CodeEditorTextView) {
    Self.textViews.add(textView)
    if self.shouldUseExtendedKeyboard(for: textView) {
      self.cancelRemoval(for: textView)
      let currentEditorType = self.currentEditorType(for: textView)
      if textView.inputAccessoryView == nil {
        self.editorType = currentEditorType
        self.updateAccessoryView(for: textView)
        textView.reloadInputViews()
      } else if currentEditorType != self.editorType {
        self.editorType = currentEditorType
        self.updateAccessoryView(for: textView)
        textView.reloadInputViews()
      }
    } else if textView.inputAccessoryView != nil {
      self.scheduleRemoval(for: textView) { [weak textView] in
        textView?.inputAccessoryView = nil
        textView?.reloadInputViews()
      }
    }
  }

  func toggleKeyboard(for textView: CodeEditorTextView) {
    self.showingCursorKeys.toggle()
    self.updateAccessoryView(for: textView)
    textView.reloadInputViews()
  }
  
  /// Replaces the keys with the ones for a keyboard of the given width.
  private func updateKeys(for textView: CodeEditorTextView, width: CGFloat) {
    guard let stack = self.accessoryStack else {
      return
    }
    for view in stack.arrangedSubviews {
      stack.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
    for view in self.keyboardItems(for: textView, width: width) {
      stack.addArrangedSubview(view)
    }
  }

  private func updateAccessoryView(for textView: CodeEditorTextView) {
    if let accessoryView = self.accessoryView {
      self.updateKeys(for: textView, width: accessoryView.keysWidth)
    } else {
      // The keys are updated if the keyboard turns out to have a different width
      let width = textView.window?.bounds.width ?? UIScreen.main.bounds.width
      let stack = UIStackView(arrangedSubviews: self.keyboardItems(for: textView, width: width))
      stack.axis = .horizontal
      stack.alignment = .center
      stack.distribution = .fill
      stack.translatesAutoresizingMaskIntoConstraints = false
      let inputView = AccessoryView(frame: CGRect(x: 0, y: 0, width: width, height: 44),
                                    inputViewStyle: .keyboard)
      inputView.keysWidth = width
      inputView.onWidthChange = { [weak self, weak textView] width in
        if let self, let textView {
          self.updateKeys(for: textView, width: width)
          textView.updateCompleteKey()
        }
      }
      inputView.autoresizingMask = UIView.AutoresizingMask.flexibleRightMargin.union(.flexibleWidth)
      inputView.translatesAutoresizingMaskIntoConstraints = false
      inputView.isUserInteractionEnabled = true
      // Subviews are allowed to paint outside `inputView`'s own bounds so `backgroundView`
      // below can bleed into the sliver that is otherwise left unblurred between this bar
      // and the system keyboard's own (top-rounded) glass background underneath it.
      inputView.clipsToBounds = false
      let backgroundView = self.accessoryBackgroundView()
      backgroundView.translatesAutoresizingMaskIntoConstraints = false
      inputView.addSubview(backgroundView)
      inputView.addSubview(stack)
      // Until the keys are updated for a smaller width, they do not fit into the view
      let trailing = stack.trailingAnchor.constraint(equalTo: inputView.trailingAnchor)
      trailing.priority = UILayoutPriority(999)
      let leading = stack.leadingAnchor.constraint(equalTo: inputView.leadingAnchor)
      inputView.leading = leading
      inputView.trailing = trailing
      NSLayoutConstraint.activate([
        backgroundView.leadingAnchor.constraint(equalTo: inputView.leadingAnchor),
        backgroundView.trailingAnchor.constraint(equalTo: inputView.trailingAnchor),
        backgroundView.topAnchor.constraint(equalTo: inputView.topAnchor),
        backgroundView.bottomAnchor.constraint(equalTo: inputView.bottomAnchor,
                                               constant: iPhoneKeyboard.backgroundBleed),
        leading,
        trailing,
        stack.centerYAnchor.constraint(equalTo: inputView.centerYAnchor),
        inputView.heightAnchor.constraint(equalToConstant: 44)
      ])
      self.accessoryView = inputView
      self.accessoryStack = stack
    }
    textView.inputAccessoryView = self.accessoryView
  }

  /// A background matching the system keyboard's own glass material as closely as possible:
  /// `UIGlassEffect` on iOS 26+, falling back to a comparably translucent blur on older versions.
  private func accessoryBackgroundView() -> UIVisualEffectView {
    if #available(iOS 26.0, *) {
      return UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    } else {
      return UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    }
  }

  /// Returns the keys and the spaces between them for a keyboard of the given width.
  private func keyboardItems(for textView: CodeEditorTextView, width: CGFloat) -> [UIView] {
    let isMedium = width >= Self.mediumWidth
    let isLarge = width >= Self.largeWidth
    let items: [UIView]
    if self.editorType == .scheme {
      // The Complete key is shown next to the key toggling the cursor keys in both key sets
      let complete = self.iconButton("arrow.right.to.line",
                                     color: "CompleteKeyColor",
                                     tag: .complete,
                                     to: textView)
      let close = self.iconButton("keyboard.chevron.compact.down",
                                  pressed: "keyboard",
                                  dark: true,
                                  inset: false,
                                  tag: .dismissKeyboard,
                                  to: textView)
      if self.showingCursorKeys {
        let indent = self.iconButton("increase.indent", tag: .indent, to: textView)
        let undent = self.iconButton("decrease.indent", tag: .undent, to: textView)
        let comment = self.iconButton("text.bubble", tag: .comment, to: textView)
        let uncomment = self.iconButton("bubble.left", tag: .uncomment, to: textView)
        let cursorLeft = self.textButton("←", tag: .cursorLeft, to: textView)
        let cursorRight = self.textButton("→", tag: .cursorRight, to: textView)
        let cursorUp = self.textButton("↑", tag: .cursorUp, to: textView)
        let cursorDown = self.textButton("↓", tag: .cursorDown, to: textView)
        let cursorNav = self.iconButton("arrow.up.arrow.down.circle.fill",
                                        pressed: "arrow.up.arrow.down.circle",
                                        dark: true,
                                        inset: false,
                                        tag: .toggleKeyboard,
                                        to: textView)
        items = self.row([indent, undent, comment, uncomment,
                          cursorLeft, cursorRight, cursorUp, cursorDown],
                         trailing: [complete, cursorNav, close],
                         width: width)
      } else {
        let plus = self.textButton("+", tag: .plus, to: textView)
        let dash = self.textButton("–", tag: .dash, to: textView)
        let times = self.textButton("*", tag: .times, to: textView)
        let quote = self.textButton("'", tag: .quote, to: textView)
        let doubleQuote = self.textButton("\"", tag: .doubleQuote, to: textView)
        let parenLeft = self.textButton("(", tag: .parenLeft, to: textView)
        let parenRight = self.textButton(")", tag: .parenRight, to: textView)
        let equals = self.textButton("=", tag: .equals, to: textView)
        let question = self.textButton("?", tag: .question, to: textView)
        let exclamation = self.textButton("!", tag: .exclamation, to: textView)
        let hash = self.textButton("#", tag: .hash, to: textView)
        let cursorNav = self.iconButton("arrow.up.arrow.down.circle",
                                        pressed: "arrow.up.arrow.down.circle.fill",
                                        dark: true,
                                        inset: false,
                                        tag: .toggleKeyboard,
                                        to: textView)
        var leading = [dash, times, quote, doubleQuote, parenLeft, parenRight]
        if isLarge {
          leading.insert(plus, at: 0)
          leading.append(contentsOf: [equals, hash, exclamation])
        } else if isMedium {
          leading.append(contentsOf: [hash, exclamation])
        }
        leading.append(question)
        items = self.row(leading, trailing: [complete, cursorNav, close], width: width)
      }
    } else if self.showingCursorKeys {
      let undo = self.iconButton("arrow.uturn.backward", tag: .undo, to: textView)
      let redo = self.iconButton("arrow.uturn.forward", tag: .redo, to: textView)
      let indent = self.iconButton("increase.indent", tag: .indent, to: textView)
      let undent = self.iconButton("decrease.indent", tag: .undent, to: textView)
      let cursorLeft = self.textButton("←", tag: .cursorLeft, to: textView)
      let cursorRight = self.textButton("→", tag: .cursorRight, to: textView)
      let cursorUp = self.textButton("↑", tag: .cursorUp, to: textView)
      let cursorDown = self.textButton("↓", tag: .cursorDown, to: textView)
      let cursorNav = self.iconButton("arrow.up.arrow.down.circle.fill",
                                      pressed: "arrow.up.arrow.down.circle",
                                      dark: true,
                                      inset: false,
                                      tag: .toggleKeyboard,
                                      to: textView)
      let close = self.iconButton("keyboard.chevron.compact.down",
                                  pressed: "keyboard",
                                  dark: true,
                                  inset: false,
                                  tag: .dismissKeyboard,
                                  to: textView)
      items = self.row([undo, redo, indent, undent,
                        cursorLeft, cursorRight, cursorUp, cursorDown],
                       trailing: [cursorNav, close],
                       width: width)
    } else {
      let hash = self.textButton("#", tag: .hash, to: textView)
      let plus = self.textButton("+", tag: .plus, to: textView)
      let dash = self.textButton("–", tag: .dash, to: textView)
      let underscore = self.textButton("_", tag: .underscore, to: textView)
      let times = self.textButton("*", tag: .times, to: textView)
      let backquote = self.textButton("`", tag: .backquote, to: textView)
      let doubleQuote = self.textButton("\"", tag: .doubleQuote, to: textView)
      let question = self.textButton("?", tag: .question, to: textView)
      let bracket = self.textButton(">", tag: .bracket, to: textView)
      let parenLeft = self.textButton("(", tag: .parenLeft, to: textView)
      let parenRight = self.textButton(")", tag: .parenRight, to: textView)
      let cursorNav = self.iconButton("arrow.up.arrow.down.circle",
                                      pressed: "arrow.up.arrow.down.circle.fill",
                                      dark: true,
                                      inset: false,
                                      tag: .toggleKeyboard,
                                      to: textView)
      let close = self.iconButton("keyboard.chevron.compact.down",
                                  pressed: "keyboard",
                                  dark: true,
                                  inset: false,
                                  tag: .dismissKeyboard,
                                  to: textView)
      var leading = [hash]
      if isLarge {
        leading.append(plus)
      }
      leading.append(contentsOf: [dash, underscore, times, backquote, doubleQuote])
      if isMedium {
        leading.append(bracket)
      }
      if isLarge {
        leading.append(question)
      }
      leading.append(contentsOf: [parenLeft, parenRight])
      items = self.row(leading, trailing: [cursorNav, close], width: width)
    }
    return items
  }

  /// Arranges keys in a row: the `leading` keys from the left, and the `trailing` keys at the
  /// right. If the keys do not fit into `width` with the regular key widths and spacing, the
  /// regular keys get narrower, and the space between keys gets smaller. If this is not enough,
  /// the regular keys get as narrow as needed.
  private func row(_ leading: [UIButton], trailing: [UIButton], width: CGFloat) -> [UIView] {
    let keys = leading + trailing
    let widthConstraints = keys.map { key in
      key.constraints.first { $0.firstAttribute == .width && $0.secondItem == nil }
    }
    let keyWidths = widthConstraints.map { $0?.constant ?? 31 }
    var space = Self.buttonSpace
    if Self.buttonSpace + keyWidths.reduce(0, { $0 + $1 + Self.buttonSpace }) > width - 2 {
      space = Self.compactButtonSpace
      let regular = widthConstraints.compactMap { $0 }.filter { $0.constant == Self.buttonWidth }
      let fixed = keyWidths.reduce(0, +) - CGFloat(regular.count) * Self.buttonWidth
      let room = width - 2 - fixed - CGFloat(keys.count + 1) * space
      let keyWidth = min(Self.compactButtonWidth, room / CGFloat(max(regular.count, 1)))
      for constraint in regular {
        constraint.constant = keyWidth
      }
    }
    var items: [UIView] = [self.fixedSpace(space)]
    for (i, key) in leading.enumerated() {
      items.append(key)
      items.append(i == leading.count - 1 ? self.flexibleSpace() : self.fixedSpace(space))
    }
    for key in trailing {
      items.append(key)
      items.append(self.fixedSpace(space))
    }
    return items
  }

  private func fixedSpace(_ width: CGFloat = iPhoneKeyboard.buttonSpace) -> UIView {
    let spacer = UIView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.widthAnchor.constraint(equalToConstant: width).isActive = true
    spacer.setContentHuggingPriority(.required, for: .horizontal)
    spacer.setContentCompressionResistancePriority(.required, for: .horizontal)
    return spacer
  }

  private func flexibleSpace() -> UIView {
    let spacer = UIView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
    spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return spacer
  }
  
  private func textButton(_ title: String,
                          tag: KeyTag,
                          to textView: CodeEditorTextView) -> UIButton {
    let button = UIButton(type: .roundedRect)
    button.tag = tag.rawValue
    button.heightAnchor.constraint(equalToConstant: 32).isActive = true
    button.widthAnchor.constraint(equalToConstant: Self.buttonWidth).isActive = true
    button.setTitle(title, for: .normal)
    button.setTitleColor(.label, for: .normal)
    button.setTitleColor(UIColor(named: "KeyHighlightColor"), for: .highlighted)
    button.backgroundColor = UIColor(named: "KeyColor")
    button.translatesAutoresizingMaskIntoConstraints = false
    return self.styleButton(button, to: textView)
  }

  private func iconButton(_ name: String,
                          pressed hl: String? = nil,
                          dark: Bool = false,
                          color: String? = nil,
                          inset: Bool = true,
                          tag: KeyTag,
                          to textView: CodeEditorTextView) -> UIButton {
    let imgConfig = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular, scale: .default)
    let button = UIButton(type: .roundedRect)
    button.tag = tag.rawValue
    if inset {
      button.heightAnchor.constraint(equalToConstant: 32).isActive = true
      button.widthAnchor.constraint(equalToConstant: Self.buttonWidth).isActive = true
      button.setImage(UIImage(systemName: name, withConfiguration: imgConfig)!, for: .normal)
      if let hl {
        button.setImage(UIImage(systemName: hl, withConfiguration: imgConfig)!, for: .highlighted)
      }
    } else {
      button.heightAnchor.constraint(equalToConstant: 32).isActive = true
      button.widthAnchor.constraint(equalToConstant: 30).isActive = true
      button.setImage(UIImage(systemName: name)!, for: .normal)
      if let hl {
        button.setImage(UIImage(systemName: hl)!, for: .highlighted)
      }
    }
    button.tintColor = .label
    button.backgroundColor = UIColor(named: color ?? (dark ? "DarkKeyColor" : "KeyColor"))
    button.translatesAutoresizingMaskIntoConstraints = false
    return self.styleButton(button, to: textView)
  }
}
