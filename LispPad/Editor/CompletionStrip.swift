//
//  CompletionStrip.swift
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

import UIKit
import SwiftUI
import Observation

///
/// The state of a completion strip.
///
@Observable
final class CompletionStripModel {

  /// The completions
  var items: [CompletionItem] = []

  /// The completion whose signature and documentation are shown above the strip
  var callout: CompletionItem? = nil

  /// Called when a completion should be shown in the callout, or with `nil` to close it
  @ObservationIgnored var onCallout: ((CompletionItem?) -> Void)? = nil

  /// Called when a completion is tapped
  @ObservationIgnored var onAccept: ((CompletionItem) -> Void)? = nil

  /// Called when the strip is closed
  @ObservationIgnored var onClose: (() -> Void)? = nil

  /// Returns the action for showing the documentation of a completion, if there is any
  @ObservationIgnored var documentationAction: ((CompletionItem) -> (() -> Void)?)? = nil
}

///
/// A strip of chips, one for each completion, with a badge for the kind of the completion and
/// its name. Tapping a chip inserts the completion; a long press shows its signature and
/// documentation. While these are shown, tapping another chip shows the ones of its completion.
///
struct CompletionStripView: View {
  @Bindable var model: CompletionStripModel

  var body: some View {
    VStack(spacing: 0) {
      if let item = self.model.callout {
        CompletionStripView.callout(item, model: self.model)
          .padding(.horizontal, CompletionStrip.calloutMargin)
          .padding(.bottom, CompletionStrip.calloutGap)
      }
      self.strip
    }
    // The strip stays in place if the callout is higher than expected
    .frame(minHeight: 0, maxHeight: .infinity, alignment: .bottom)
  }

  /// The chips scroll below the close button, which floats above them at the trailing end
  private var strip: some View {
    let items = Array(self.model.items.enumerated())
    return ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(items, id: \.offset) { (_, item) in
            self.chip(item)
          }
        }
        .padding(.leading, 6)
        // The last chip can be scrolled out from under the close button
        .padding(.trailing, CompletionStrip.closeButtonWidth)
        .id("chips")
      }
      .onChange(of: self.model.items) {
        proxy.scrollTo("chips", anchor: .leading)
      }
      .contentShape(Rectangle())
      .onTapGesture {
        // Taps between or next to the chips close the callout
        if self.model.callout != nil {
          self.model.onCallout?(nil)
        }
      }
    }
    .frame(height: CompletionStrip.height)
    .overlay(alignment: .trailing) {
      Button {
        self.model.onClose?()
      } label: {
        ExitButton(size: CompletionStrip.buttonSize, legacySize: CompletionStrip.legacyButtonSize)
          .frame(width: CompletionStrip.closeButtonWidth, height: CompletionStrip.height)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Close completions")
      .accessibilityHint("")
    }
  }

  private func chip(_ item: CompletionItem) -> some View {
    HStack(spacing: 5) {
      Text(item.kind.badge)
        .font(.system(size: 9, weight: .bold, design: .monospaced))
        .foregroundStyle(.white)
        .frame(width: 15, height: 15)
        .background(CompletionList.color(item.kind), in: RoundedRectangle(cornerRadius: 4))
      Text(item.name)
        .font(.system(size: 14, design: .monospaced))
        .kerning(CompletionPopup.kerning)
        .foregroundStyle(.primary)
        .lineLimit(1)
    }
    .padding(.horizontal, 8)
    .frame(height: CompletionStrip.chipHeight)
    .background(self.model.callout == item ? Color.accentColor.opacity(0.25)
                  : Color(uiColor: UIColor(named: "KeyColor") ?? .secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 6))
    .overlay(RoundedRectangle(cornerRadius: 6)
               .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5))
    .contentShape(RoundedRectangle(cornerRadius: 6))
    // Lifting the finger after a long press must not count as a tap. While the callout is
    // shown, a tap on another chip shows that completion in the callout, and a tap on the chip
    // of the shown completion closes the callout.
    .gesture(LongPressGesture(minimumDuration: 0.4)
               .onEnded { _ in
                 self.model.onCallout?(item)
               }
               .exclusively(before: TapGesture()
                                      .onEnded {
                                        if self.model.callout == nil {
                                          self.model.onAccept?(item)
                                        } else {
                                          self.model.onCallout?(
                                            self.model.callout == item ? nil : item)
                                        }
                                      }))
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
    .accessibilityAction {
      self.model.onAccept?(item)
    }
    .accessibilityAction(named: "Show documentation") {
      self.model.onCallout?(item)
    }
  }

  /// The signature and documentation of a completion, shown above the strip on a long press.
  /// The buttons are stacked at the trailing edge: the one for closing the callout at the top,
  /// the ones for showing the full documentation and for inserting the completion at the bottom.
  /// The callout is as high as the proposed height; the documentation is truncated if needed.
  static func callout(_ item: CompletionItem, model: CompletionStripModel) -> some View {
    HStack(alignment: .top, spacing: 10) {
      VStack(alignment: .leading, spacing: 6) {
        CompletionList.label(item)
          .font(CompletionStrip.signatureFont)
          .kerning(CompletionPopup.kerning)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        CompletionList.documentation(item, width: nil, shrinks: true)
      }
      .padding(.top, 4)
      VStack(spacing: 0) {
        Button {
          model.onCallout?(nil)
        } label: {
          ExitButton(size: CompletionStrip.buttonSize, legacySize: CompletionStrip.legacyButtonSize)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Close documentation")
        .accessibilityHint("")
        Spacer(minLength: CompletionStrip.calloutButtonSpacing)
        if let action = model.documentationAction?(item) {
          Button(action: action) {
            CompletionStripView.calloutButton("book", legacyName: "book.circle")
          }
          .accessibilityLabel("Documentation")
          .padding(.bottom, CompletionStrip.calloutButtonSpacing)
        }
        Button {
          model.onAccept?(item)
        } label: {
          CompletionStripView.calloutButton("checkmark", legacyName: "checkmark.circle")
        }
        .accessibilityLabel("Insert")
      }
      .buttonStyle(.plain)
    }
    .padding(CompletionStrip.calloutPadding)
    .frame(maxWidth: .infinity, alignment: .leading)
    // The shadow belongs to the background only. Otherwise, each of the glass buttons also gets
    // a shadow.
    .background {
      RoundedRectangle(cornerRadius: 12)
        .fill(.regularMaterial)
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
    }
    .overlay(RoundedRectangle(cornerRadius: 12)
               .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5))
  }

  static func calloutButton(_ systemName: String, legacyName: String) -> some View {
    ImageButton(systemName: systemName,
                legacyName: legacyName,
                size: CompletionStrip.buttonSize,
                legacySize: CompletionStrip.legacyButtonSize)
      .contentShape(Rectangle())
  }
}

///
/// An invisible view at the top of the keyboard. In contrast to the keyboard notifications, it
/// also moves while the user drags the keyboard down.
///
private final class KeyboardTracker: UIView {
  var onMove: ((CGFloat) -> Void)? = nil

  override var center: CGPoint {
    didSet {
      if self.center != oldValue {
        self.onMove?(self.superview?.convert(self.center, to: nil).y ?? 0)
      }
    }
  }

  /// The view whose keyboard layout guide is followed
  private weak var trackedView: UIView? = nil

  /// Adds the view to `window` and makes it follow the keyboard. The layout guide of the window
  /// itself does not follow the keyboard, but the one of its root view does. SwiftUI does not
  /// support adding subviews to the root view; this is why this view is added to the window.
  func track(in window: UIWindow) {
    guard let view = window.rootViewController?.view, view.isDescendant(of: window),
          self.superview !== window || self.trackedView !== view else {
      return
    }
    self.removeFromSuperview()
    self.isUserInteractionEnabled = false
    self.translatesAutoresizingMaskIntoConstraints = false
    self.trackedView = view
    window.addSubview(self)
    NSLayoutConstraint.activate([
      self.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      self.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      self.topAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
      self.heightAnchor.constraint(equalToConstant: 0)
    ])
  }
}

///
/// A strip of completions of the name in front of the cursor of a `CodeEditorTextView`, shown
/// right above the keyboard. Like the popup, the strip is a subview of the window of the text
/// view, which keeps the keyboard focus. While the strip is shown, the editor scrolls its text
/// above the strip, and the input line of the console moves up.
///
/// The strip is used on iPhones with the on-screen keyboard, where the popup would cover most
/// of the room above the keyboard. This includes an unfolded iPhone Duo in landscape. The strip
/// is only shown if enough of the text stays visible. If console and editor are shown side by
/// side, it only covers the one that is edited.
///
/// In an editor, the strip is only shown while there are completions. In the console, this
/// would move the input line up and down while typing. There, the strip stays open once it was
/// shown, even if there are no completions, until the input is empty, the user closes the
/// strip, or the keyboard is hidden.
///
final class CompletionStrip: NSObject {

  /// The height of the strip
  static let height: CGFloat = 38

  /// The height of the chips in the strip
  static let chipHeight: CGFloat = 28

  /// The size of the round buttons of the strip and the callout, as in the canvas dialog
  static let buttonSize: CGFloat = 26
  static let legacyButtonSize: CGFloat = 20

  /// The width of the area of the close button at the trailing end of the strip
  static let closeButtonWidth: CGFloat = 40

  /// The font of the signature in the callout
  static let signatureFont = Font.system(size: 13, design: .monospaced)

  /// The space between the callout and the strip, and next to the callout
  static let calloutGap: CGFloat = 6
  static let calloutMargin: CGFloat = 8

  /// The padding of the callout, the minimum space between its buttons, and its minimum height,
  /// which is the one needed for three buttons
  static let calloutPadding: CGFloat = 12
  static let calloutButtonSpacing: CGFloat = 6
  static let minCalloutHeight = 3 * buttonSize + 2 * calloutButtonSpacing + 2 * calloutPadding

  /// The text view whose names are completed
  weak var textView: CodeEditorTextView?

  /// The model of the strip
  let model = CompletionStripModel()

  /// Is the strip shown?
  private(set) var isVisible = false

  /// The shown completions, or `nil` if the strip is hidden or, in the console, empty
  private(set) var completions: LispCompletions? = nil

  /// Were the completions requested explicitly, e.g. with the Complete key?
  private var explicitly = false

  /// The location of the name for which the strip was closed; completions are not shown
  /// automatically again for this name
  private var dismissedLocation: Int? = nil

  /// Did the user close the strip of the console? It is not shown automatically again before
  /// the input was empty.
  private var dismissedInput = false

  /// The last completion inserted in the console and its location; it is not completed further
  /// before the name changes
  private var accepted: (location: Int, name: String)? = nil

  /// The view holding the strip
  private var container: UIView? = nil
  private var background: UIView? = nil
  private var hosting: UIHostingController<CompletionStripView>? = nil

  /// The frame of the callout in the coordinates of `container`, or `nil` if it is not shown
  private var calloutFrame: CGRect? = nil

  /// The top of the keyboard when the strip was placed
  private var keyboardTop: CGFloat = 0

  /// Notices when the user drags the keyboard down
  private let tracker = KeyboardTracker()

  /// Pending refresh
  private var refreshScheduled = false

  /// Was the strip hidden only because there was not enough room, e.g. while or after rotating
  /// the device? It is shown again as soon as there is.
  private var waitsForRoom = false
  private var pendingReturn: DispatchWorkItem? = nil

  override init() {
    super.init()
    NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                           name: CompletionRoom.keyboardChanged, object: nil)
    self.tracker.onMove = { [weak self] top in
      self?.keyboardMoved(to: top)
    }
    self.model.onAccept = { [weak self] item in
      self?.accept(item)
    }
    self.model.onClose = { [weak self] in
      self?.dismiss()
    }
    self.model.onCallout = { [weak self] item in
      self?.showCallout(item)
    }
    self.model.documentationAction = { [weak self] item in
      self?.textView?.documentationAction(for: item.name)
    }
  }

  /// Does the strip stay open without completions? This is the case in the console.
  private var persists: Bool {
    return self.textView?.textStorageDelegate.console ?? false
  }

  // MARK: - Events of the text view

  /// Called after the text changed: the strip is updated.
  func textDidChange() {
    if self.textView?.textStorage.length == 0 {
      self.dismissedInput = false
      self.accepted = nil
      self.waitsForRoom = false
    } else if !self.persists {
      self.waitsForRoom = false
    }
    if self.isVisible {
      if self.model.callout != nil {
        self.model.callout = nil
      }
      self.scheduleRefresh()
    }
  }

  /// Called after text was typed: completions are shown right away if a name is being typed
  /// and completions are suggested automatically.
  func textTyped(_ text: String) {
    let str = text as NSString
    guard !self.isVisible, str.length == 1, !TextFormatter.isNameDelimiter(str.character(at: 0)),
          let textView = self.textView,
          textView.suggestsCompletions,
          !textView.usesCompletionPopup else {
      return
    }
    // Wait until the text view processed the change
    DispatchQueue.main.async { [weak self] in
      guard let self, let textView = self.textView, textView.isFirstResponder, !self.isVisible,
            !(self.persists && self.dismissedInput),
            let completions = textView.lispCompletions(explicitly: false) else {
        return
      }
      // Not again for a name whose completions were closed
      if let location = self.dismissedLocation {
        if location == completions.range.location {
          return
        }
        self.dismissedLocation = nil
      }
      _ = self.show(completions, explicitly: false)
    }
  }

  /// Called after the selection changed: the strip is updated or hidden.
  func selectionDidChange() {
    if self.isVisible {
      self.scheduleRefresh()
    } else if !self.persists {
      self.waitsForRoom = false
    }
  }

  /// Called after the layout changed, e.g. after a rotation: the strip is moved, hidden, or
  /// shown again.
  func layoutDidChange() {
    self.scheduleRefresh()
  }

  /// Called when the text view stops being the first responder or leaves its window.
  func textViewDidResign() {
    self.hide(withKeyboard: true)
  }

  // MARK: - Showing and hiding

  /// Shows the completions of the name in front of the cursor, if there is room for them.
  /// Without completions, the strip is only shown in the console, unless the input is empty.
  /// Returns `false` if nothing is shown.
  @discardableResult
  func show(explicitly: Bool) -> Bool {
    guard let textView = self.textView, textView.completesNames else {
      self.hide()
      return false
    }
    let completions = textView.lispCompletions(explicitly: explicitly)
    guard completions != nil || (self.persists && textView.textStorage.length > 0) else {
      self.hide()
      return false
    }
    if explicitly {
      self.dismissedLocation = nil
      self.dismissedInput = false
      self.accepted = nil
    }
    return self.show(completions, explicitly: explicitly)
  }

  /// Shows the given completions above the keyboard; without completions, the strip is empty.
  /// Returns `false` and hides the strip if there is not enough room.
  private func show(_ completions: LispCompletions?, explicitly: Bool) -> Bool {
    guard let textView = self.textView,
          let window = textView.window,
          !textView.usesCompletionPopup else {
      self.hide()
      return false
    }
    guard let keyboardTop = CompletionRoom.keyboardTop(in: window),
          CompletionRoom.suffices(for: textView, popup: false, stripShown: self.isVisible) else {
      let waits = self.isVisible || self.waitsForRoom
      self.hide()
      self.waitsForRoom = waits
      return false
    }
    self.waitsForRoom = false
    let wasVisible = self.isVisible
    let items = completions?.items ?? []
    if self.model.items.map(\.name) != items.map(\.name) {
      self.model.callout = nil
    }
    if self.model.items != items {
      self.model.items = items
    }
    self.isVisible = true
    self.keyboardTop = keyboardTop
    self.completions = completions
    self.explicitly = explicitly
    let container = self.container ?? self.makeContainer()
    if container.window !== window {
      container.removeFromSuperview()
      window.addSubview(container)
    }
    window.bringSubviewToFront(container)
    let pane = CompletionRoom.paneFrame(for: textView, in: window)
    let safe = window.bounds.inset(by: UIEdgeInsets(top: 0, left: window.safeAreaInsets.left,
                                                    bottom: 0, right: window.safeAreaInsets.right))
                            .intersection(CGRect(x: pane.minX, y: window.bounds.minY,
                                                 width: pane.width, height: window.bounds.height))
    // The callout is shown above the strip; it is limited to the room above the keyboard. If
    // there is little room, e.g. in landscape, it also covers the navigation bar.
    var calloutHeight: CGFloat = 0
    if let item = self.model.callout {
      let size = UIHostingController(rootView: CompletionStripView.callout(item, model: self.model)
                                                 .padding(.horizontal, Self.calloutMargin)
                                                 .fixedSize(horizontal: false, vertical: true))
        .sizeThatFits(in: CGSize(width: safe.width, height: .greatestFiniteMagnitude))
      let room = keyboardTop - Self.height - Self.calloutGap - window.bounds.minY -
                 max(window.safeAreaInsets.top, Self.calloutMargin)
      calloutHeight = min(ceil(size.height), max(room, Self.minCalloutHeight)) + Self.calloutGap
    }
    let height = Self.height + calloutHeight
    // While the callout is shown, the container covers everything above the keyboard, such that
    // taps outside of the callout only close it
    if self.model.callout == nil {
      container.frame = CGRect(x: pane.minX, y: keyboardTop - height,
                               width: pane.width, height: height)
    } else {
      container.frame = CGRect(x: window.bounds.minX, y: window.bounds.minY,
                               width: window.bounds.width,
                               height: keyboardTop - window.bounds.minY)
    }
    let contentTop = container.bounds.height - height
    // The background only covers the strip
    self.background?.frame = CGRect(x: pane.minX - container.frame.minX,
                                    y: contentTop + calloutHeight,
                                    width: pane.width, height: Self.height)
    // The chips stay within the safe area, e.g. next to the camera in landscape
    let content = CGRect(x: safe.minX - container.frame.minX, y: contentTop,
                         width: safe.width, height: height)
    self.hosting?.view.frame = content
    self.calloutFrame = self.model.callout == nil
                          ? nil
                          : CGRect(x: content.minX + Self.calloutMargin,
                                   y: contentTop,
                                   width: content.width - 2 * Self.calloutMargin,
                                   height: max(0, calloutHeight - Self.calloutGap))
    container.isHidden = false
    self.tracker.track(in: window)
    if !wasVisible {
      textView.completionStripDidChange(height: Self.height)
    }
    return true
  }

  /// Shows the signature and documentation of `item` above the strip, or hides them if `item`
  /// is `nil`.
  private func showCallout(_ item: CompletionItem?) {
    guard self.isVisible else {
      return
    }
    self.model.callout = item
    _ = self.show(self.completions, explicitly: self.explicitly)
  }

  /// Hides the strip. `withKeyboard` is true if this is because the keyboard is going away.
  func hide(withKeyboard: Bool = false) {
    let wasVisible = self.isVisible
    self.model.callout = nil
    self.calloutFrame = nil
    self.isVisible = false
    self.waitsForRoom = false
    self.completions = nil
    self.explicitly = false
    self.container?.isHidden = true
    self.container?.removeFromSuperview()
    self.tracker.removeFromSuperview()
    if wasVisible {
      self.textView?.completionStripDidChange(height: 0, withKeyboard: withKeyboard)
    }
  }

  /// Hides the strip because the documentation of a definition is shown. In the console, the
  /// documentation is shown above the input line, so that only the callout is closed.
  func documentationWillShow() {
    if self.persists {
      self.showCallout(nil)
    } else {
      self.hide()
    }
  }

  /// Hides the strip because the user closed it. Completions are not shown automatically again
  /// for the same name in an editor, and for the current input in the console.
  func dismiss() {
    self.dismissedInput = true
    if let completions = self.completions {
      self.dismissedLocation = completions.range.location
    }
    self.hide()
  }

  private func makeContainer() -> UIView {
    let container = UIView()
    container.backgroundColor = .clear
    let background: UIVisualEffectView
    if #available(iOS 26.0, *) {
      background = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    } else {
      background = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
    }
    background.translatesAutoresizingMaskIntoConstraints = true
    let hosting = UIHostingController(rootView: CompletionStripView(model: self.model))
    hosting.view.backgroundColor = .clear
    hosting.view.translatesAutoresizingMaskIntoConstraints = true
    if #available(iOS 16.4, *) {
      hosting.safeAreaRegions = []
    }
    let tap = UITapGestureRecognizer(target: self, action: #selector(tappedOutsideCallout(_:)))
    tap.delegate = self
    container.addGestureRecognizer(tap)
    container.addSubview(background)
    container.addSubview(hosting.view)
    self.container = container
    self.background = background
    self.hosting = hosting
    return container
  }

  @objc private func tappedOutsideCallout(_ recognizer: UITapGestureRecognizer) {
    self.showCallout(nil)
  }

  // MARK: - Updating

  /// Updates the strip after the current event, e.g. after the text or the selection changed.
  private func scheduleRefresh() {
    if self.waitsForRoom {
      self.scheduleReturn()
    }
    guard self.isVisible && !self.refreshScheduled else {
      return
    }
    self.refreshScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else {
        return
      }
      self.refreshScheduled = false
      self.refresh()
    }
  }

  /// Shows a strip again that was hidden because there was not enough room, if there is now.
  /// This waits until the layout does not change anymore: while the device is rotated, the
  /// keyboard and the text view are not where they belong yet.
  private func scheduleReturn() {
    self.pendingReturn?.cancel()
    let work = DispatchWorkItem { [weak self] in
      if let self, self.waitsForRoom, !self.isVisible, self.textView?.isFirstResponder ?? false {
        self.show(explicitly: false)
      }
    }
    self.pendingReturn = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
  }

  /// Updates the strip for the name in front of the cursor. In an editor, the strip is hidden
  /// if the cursor is not in the name whose completions are shown anymore. In the console, it
  /// is hidden if the input is empty or is not a command.
  private func refresh() {
    guard self.isVisible, let textView = self.textView else {
      return
    }
    guard self.persists else {
      guard let shown = self.completions,
            let completions = textView.lispCompletions(explicitly: self.explicitly),
            completions.range.location == shown.range.location else {
        self.hide()
        return
      }
      _ = self.show(completions, explicitly: self.explicitly)
      return
    }
    guard textView.textStorage.length > 0, textView.completesNames else {
      self.hide()
      return
    }
    var explicitly = self.explicitly
    var completions = textView.lispCompletions(explicitly: explicitly)
    // Explicitly requested completions are the ones of a single name
    if explicitly && (completions == nil ||
                      completions?.range.location != self.completions?.range.location) {
      explicitly = false
      completions = textView.lispCompletions(explicitly: false)
    }
    if let accepted = self.accepted, let current = completions {
      if current.range.location == accepted.location && current.prefix == accepted.name {
        completions = nil
      } else {
        self.accepted = nil
      }
    }
    _ = self.show(completions, explicitly: explicitly)
  }

  // MARK: - Choosing a completion

  /// Replaces the name being completed with the given completion.
  func accept(_ item: CompletionItem) {
    guard let completions = self.completions, let textView = self.textView else {
      return
    }
    guard self.persists else {
      self.hide()
      textView.replace(completions.range, with: item.name)
      return
    }
    self.model.callout = nil
    self.accepted = (completions.range.location, item.name)
    textView.replace(completions.range, with: item.name)
    self.scheduleRefresh()
  }

  /// Hides the strip when the keyboard is dragged down. There are no notifications before the
  /// keyboard is released. If the keyboard moves for another reason, e.g. because the device is
  /// rotated or folded, the strip follows.
  private func keyboardMoved(to top: CGFloat) {
    guard self.isVisible, let window = self.textView?.window else {
      return
    }
    guard iPhoneKeyboard.isDraggingKeyboard(in: window) else {
      self.scheduleRefresh()
      return
    }
    // The layout guide has already moved as well
    let shownTop = CompletionRoom.usesLayoutGuide(in: window)
                     ? self.keyboardTop : CompletionRoom.keyboardTop(in: window)
    if let shownTop, top > shownTop + 4 {
      self.hide(withKeyboard: true)
    }
  }

  @objc private func keyboardChanged(_ notification: Notification) {
    if CompletionRoom.shared.keyboardFrame == nil {
      // Without a keyboard, there is no strip. While the device is rotated, the keyboard goes
      // away as well, but the text view stays the first responder. If the user hides the
      // keyboard, `textViewDidResign` is called next.
      let waits = (self.isVisible || self.waitsForRoom) &&
                  self.textView?.isFirstResponder ?? false
      self.hide(withKeyboard: true)
      self.waitsForRoom = waits
    } else {
      self.scheduleRefresh()
    }
  }
}

extension CompletionStrip: UIGestureRecognizerDelegate {

  /// Only taps outside of the callout close it. Taps on the strip are handled by the strip.
  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                         shouldReceive touch: UITouch) -> Bool {
    guard let container = self.container, let callout = self.calloutFrame,
          let strip = self.background?.frame else {
      return false
    }
    let location = touch.location(in: container)
    return !strip.contains(location) && !callout.contains(location)
  }
}
