//
//  CompletionPopup.swift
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
import GameController

///
/// The state of a completion list: the completions, the selected completion, and how much of
/// the list fits on the screen.
///
@Observable
final class CompletionListModel {

  /// The completions
  var items: [CompletionItem] = []

  /// The index of the selected completion
  var selected: Int = 0

  /// The number of rows that are visible without scrolling
  var visibleRows: Int = CompletionPopup.maxRows

  /// The width of the list
  var width: CGFloat = CompletionPopup.maxWidth

  /// Is the documentation of the selected completion shown below the list?
  var showDocumentation: Bool = true

  /// The selected completion
  var selectedItem: CompletionItem? {
    guard !self.items.isEmpty else {
      return nil
    }
    return self.items[min(max(self.selected, 0), self.items.count - 1)]
  }

  /// Called when a completion is tapped
  @ObservationIgnored var onAccept: ((CompletionItem) -> Void)? = nil

  /// Called with the index of a completion on a long press
  @ObservationIgnored var onSelect: ((Int) -> Void)? = nil

  /// Returns the action for showing the full documentation of a completion, if there is any
  @ObservationIgnored var documentationAction: ((CompletionItem) -> (() -> Void)?)? = nil
}

///
/// The list of completions: one row per completion with a badge for the kind of the completion
/// and the signature or the name, with the name in bold. Below the list, the documentation of
/// the selected completion is shown, with a button for showing the full documentation. Tapping
/// a completion inserts it; a long press selects it.
///
struct CompletionList: View {
  @Bindable var model: CompletionListModel

  var body: some View {
    let items = Array(self.model.items.enumerated())
    VStack(alignment: .leading, spacing: 0) {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(items, id: \.offset) { (i, item) in
              self.row(item, index: i)
              .id(i)
            }
          }
        }
        .scrollIndicators(items.count > self.model.visibleRows ? .automatic : .never)
        .onChange(of: self.model.selected) {
          proxy.scrollTo(self.model.selected)
        }
        .onChange(of: self.model.visibleRows) {
          proxy.scrollTo(self.model.selected)
        }
        .onChange(of: self.model.items) {
          proxy.scrollTo(0, anchor: .top)
        }
      }
      .frame(height: CGFloat(min(items.count, self.model.visibleRows)) *
                     CompletionPopup.rowHeight)
      if self.model.showDocumentation, let item = self.model.selectedItem {
        Divider()
        CompletionList.documentationArea(item,
                                         width: self.model.width,
                                         action: self.model.documentationAction?(item))
      }
    }
    .frame(width: self.model.width, alignment: .topLeading)
    .background(.regularMaterial)
  }

  private func row(_ item: CompletionItem, index: Int) -> some View {
    HStack(spacing: 8) {
      Text(item.kind.badge)
        .font(.system(size: 11, weight: .bold, design: .monospaced))
        .foregroundStyle(.white)
        .frame(width: CompletionPopup.badgeSize, height: CompletionPopup.badgeSize)
        .background(CompletionList.color(item.kind), in: RoundedRectangle(cornerRadius: 4))
      CompletionList.label(item)
        .font(CompletionPopup.font)
        .kerning(CompletionPopup.kerning)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, CompletionPopup.rowInset)
    .frame(height: CompletionPopup.rowHeight)
    .contentShape(Rectangle())
    .background(index == self.model.selected ? Color.accentColor.opacity(0.25) : Color.clear)
    // Lifting the finger after a long press must not count as a tap
    .gesture(LongPressGesture(minimumDuration: 0.4)
               .onEnded { _ in
                 self.model.onSelect?(index)
               }
               .exclusively(before: TapGesture()
                                      .onEnded {
                                        self.model.onAccept?(item)
                                      }))
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(index == self.model.selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityAction {
      self.model.onAccept?(item)
    }
    .accessibilityAction(named: "Show documentation") {
      self.model.onSelect?(index)
    }
  }

  /// The area below a list of the given width: the documentation of a completion and, if there
  /// is an action for showing the full documentation, a button in the bottom right corner. The
  /// button does not cover the text. The popup measures this view for determining its height.
  static func documentationArea(_ item: CompletionItem,
                                width: CGFloat,
                                action: (() -> Void)?) -> some View {
    let buttonWidth = action == nil ? 0 : CompletionStrip.buttonSize +
                                          CompletionPopup.documentationButtonSpacing
    let textWidth = width - 2 * CompletionPopup.documentationInset.width - buttonWidth
    return HStack(alignment: .bottom, spacing: 0) {
      CompletionList.documentation(item, width: max(0, textWidth))
      if let action {
        Button(action: action) {
          CompletionStripView.calloutButton("book", legacyName: "book.circle")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Documentation")
        .frame(width: buttonWidth, alignment: .trailing)
      }
    }
    .padding(.horizontal, CompletionPopup.documentationInset.width)
    .padding(.vertical, CompletionPopup.documentationInset.height)
  }

  /// The documentation of a completion: a line describing the completion and the first lines
  /// of its documentation.
  /// If `shrinks` is true, fewer lines are shown if there is not enough room for all of them.
  static func documentation(_ item: CompletionItem,
                            width: CGFloat?,
                            shrinks: Bool = false) -> some View {
    VStack(alignment: .leading, spacing: CompletionPopup.documentationSpacing) {
      Text(item.summary)
        .font(CompletionPopup.summaryFont)
        .foregroundStyle(.tertiary)
        .lineLimit(1)
        .truncationMode(.tail)
      if let documentation = item.documentation {
        Text(documentation)
          .font(CompletionPopup.documentationFont)
          .foregroundStyle(.secondary)
          .lineLimit(CompletionPopup.maxDocumentationLines)
          .truncationMode(.tail)
          .fixedSize(horizontal: false, vertical: !shrinks)
      }
    }
    .frame(width: width, alignment: .leading)
    .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
  }

  /// The label of a completion: its signature with the name in bold, or just the name
  static func label(_ item: CompletionItem) -> Text {
    let parts = item.signatureParts
    return Text(parts.prefix) + Text(parts.name).bold().foregroundColor(.primary) +
           Text(parts.suffix)
  }

  /// The color of the badge of a kind of completion
  static func color(_ kind: CompletionKind) -> Color {
    switch kind {
      case .syntax:
        return .pink
      case .variable:
        return .teal
      case .procedure:
        return .blue
      case .constructor, .type:
        return .purple
    }
  }
}

///
/// A floating list of the completions of the name in front of the cursor of a
/// `CodeEditorTextView`, shown below or above the name. The popup is a subview of the window
/// of the text view, which keeps the keyboard focus: the text view forwards the keys for
/// choosing a completion to the popup. A tapped completion is accepted; a long press selects a
/// completion and shows its documentation. A tap outside of the popup closes it.
///
/// The popup is used on large screens (iPad, an unfolded iPhone Duo in portrait) and whenever
/// a hardware keyboard is connected. It is only shown if there is enough room for it next to
/// the name; otherwise names are not completed at all.
///
final class CompletionPopup: NSObject {

  /// The width of the list, if there is enough room for it
  static let maxWidth: CGFloat = 380

  /// The height of a row of the list
  static let rowHeight: CGFloat = 32

  /// The maximum number of visible rows
  static let maxRows = 7

  /// The minimum number of visible rows; the popup is not shown if not even these fit
  static let minRows = 3

  /// The size of the badges
  static let badgeSize: CGFloat = 18

  /// The space in front of the badges
  static let rowInset: CGFloat = 8

  /// The font of the completions
  static let font = Font.system(size: 13, design: .monospaced)

  /// The completions are set slightly tighter than usual for a monospaced font
  static let kerning: CGFloat = -0.4

  /// The font of the line describing the selected completion
  static let summaryFont = Font.system(size: 12)

  /// The font of the documentation of the selected completion
  static let documentationFont = Font.system(size: 13)

  /// The maximum number of lines of the documentation of the selected completion
  static let maxDocumentationLines = 4

  /// The space around and within the documentation of the selected completion
  static let documentationInset = CGSize(width: 10, height: 7)
  static let documentationSpacing: CGFloat = 2

  /// The space between the documentation and the button for showing the full documentation
  static let documentationButtonSpacing: CGFloat = 8

  /// The distance between the popup and the name being completed
  static let gap: CGFloat = 3

  /// The distance between the popup and the edges of the available room
  static let margin: CGFloat = 8

  /// The shortest side of a screen on which the popup is used also without a hardware keyboard
  static let largeScreenSide: CGFloat = 600

  /// How long typing needs to pause before completions are shown automatically (in seconds)
  static let automaticDelay: TimeInterval = 0.8

  /// The text view whose names are completed
  weak var textView: CodeEditorTextView?

  /// The model of the list
  let model = CompletionListModel()

  /// The shown completions, or `nil` if the popup is hidden
  private(set) var completions: LispCompletions? = nil

  /// Were the completions requested explicitly, e.g. with Tab?
  private(set) var explicitly = false

  /// The location of the name for which the popup was closed with Escape; completions are not
  /// shown automatically again for this name
  private var dismissedLocation: Int? = nil

  /// Was a completion selected with a long press? In this case, showing its documentation is
  /// more important than showing as many rows as possible.
  private var prefersDocumentation = false

  /// Is the popup shown above the name?
  private var isAbove = false

  /// The view holding the list
  private var container: UIView? = nil
  private var hosting: UIHostingController<CompletionList>? = nil

  /// Pending automatic completion and refresh
  private var automaticWorkItem: DispatchWorkItem? = nil
  private var refreshScheduled = false

  /// The height of the documentation of the last completion whose documentation was measured
  private var documentationHeightCache: (item: CompletionItem,
                                         width: CGFloat,
                                         hasButton: Bool,
                                         height: CGFloat)? = nil

  /// Notices taps outside of the popup
  private lazy var outsideTap: UITapGestureRecognizer = {
    let tap = UITapGestureRecognizer(target: self, action: #selector(tappedOutside(_:)))
    tap.cancelsTouchesInView = false
    tap.delaysTouchesEnded = false
    tap.delegate = self
    return tap
  }()

  override init() {
    super.init()
    NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged(_:)),
                                           name: CompletionRoom.keyboardChanged, object: nil)
    self.model.onAccept = { [weak self] item in
      self?.accept(item)
    }
    self.model.onSelect = { [weak self] index in
      self?.select(index)
    }
    self.model.documentationAction = { [weak self] item in
      self?.textView?.documentationAction(for: item.name)
    }
  }

  /// Is the popup shown?
  var isVisible: Bool {
    return self.completions != nil
  }

  /// Is a hardware keyboard connected?
  static var hardwareKeyboardConnected: Bool {
    return GCKeyboard.coalesced != nil
  }

  /// Is the popup used for completing names in `textView`? It is used on large screens and
  /// whenever a hardware keyboard is connected; on other devices, the popup would cover most
  /// of the room above the keyboard. This is also the case for an unfolded iPhone Duo in
  /// landscape. The orientation of the screen matters, not the one of the window, which might
  /// share the screen with another app.
  static func isUsed(for textView: UIView) -> Bool {
    if Self.hardwareKeyboardConnected {
      return true
    }
    let screen = textView.window?.windowScene?.screen.bounds ?? UIScreen.main.bounds
    if UIDevice.current.userInterfaceIdiom == .phone && screen.width > screen.height {
      return false
    }
    return min(screen.width, screen.height) >= Self.largeScreenSide
  }

  // MARK: - Events of the text view

  /// Called after the user changed the text: the list is updated.
  func textDidChange() {
    if self.isVisible {
      self.scheduleRefresh()
    }
  }

  /// Called after text was typed: completions are shown after a pause in typing if a name is
  /// being typed.
  func textTyped(_ text: String) {
    let str = text as NSString
    if !self.isVisible && str.length == 1 && !TextFormatter.isNameDelimiter(str.character(at: 0)) {
      self.scheduleAutomaticCompletion()
    } else {
      self.cancelAutomaticCompletion()
    }
  }

  /// Called after the selection changed: the list is updated or hidden.
  func selectionDidChange() {
    if self.isVisible {
      self.scheduleRefresh()
    }
  }

  /// Called after the text view scrolled or changed its layout: the popup moves along.
  func layoutDidChange() {
    if self.isVisible {
      self.scheduleRefresh()
    }
  }

  /// Called when the text view stops being the first responder or leaves its window.
  func textViewDidResign() {
    self.cancelAutomaticCompletion()
    self.hide()
  }

  // MARK: - Showing and hiding

  /// Shows the completions of the name in front of the cursor, if there are any and there is
  /// room for them. Returns `false` if nothing is shown.
  @discardableResult
  func show(explicitly: Bool) -> Bool {
    self.cancelAutomaticCompletion()
    guard let textView = self.textView,
          let completions = textView.lispCompletions(explicitly: explicitly) else {
      self.hide()
      return false
    }
    if explicitly {
      self.dismissedLocation = nil
    }
    return self.show(completions, explicitly: explicitly)
  }

  /// Shows the given completions next to the name being completed. Returns `false` and hides
  /// the popup if there is not enough room. If `keepsSide` is true, the popup stays above or
  /// below the name if there is room for it.
  private func show(_ completions: LispCompletions,
                    explicitly: Bool,
                    keepsSide: Bool = false) -> Bool {
    guard let textView = self.textView, let window = textView.window,
          textView.usesCompletionPopup else {
      self.hide()
      return false
    }
    let sameItems = self.completions?.items.map(\.name) == completions.items.map(\.name)
    let selectedName = self.isVisible ? self.model.selectedItem?.name : nil
    self.model.items = completions.items
    if !sameItems {
      // Keep the selected completion if it is still there
      if let name = selectedName,
         let index = completions.items.firstIndex(where: { $0.name == name }) {
        self.model.selected = index
      } else {
        self.model.selected = 0
      }
    }
    guard let frame = self.frame(for: completions, in: textView, window: window,
                                 keepsSide: keepsSide) else {
      self.hide()
      return false
    }
    self.completions = completions
    self.explicitly = explicitly
    let container = self.container ?? self.makeContainer()
    if container.window !== window {
      container.removeFromSuperview()
      window.addSubview(container)
    }
    window.bringSubviewToFront(container)
    container.frame = frame
    container.isHidden = false
    if self.outsideTap.view !== window {
      self.outsideTap.view?.removeGestureRecognizer(self.outsideTap)
      window.addGestureRecognizer(self.outsideTap)
    }
    return true
  }

  /// Hides the popup.
  func hide() {
    self.completions = nil
    self.explicitly = false
    self.prefersDocumentation = false
    self.container?.isHidden = true
    self.container?.removeFromSuperview()
    if self.container != nil {
      self.outsideTap.view?.removeGestureRecognizer(self.outsideTap)
    }
  }

  /// Hides the popup because the user closed it, e.g. with Escape or with a tap outside of it.
  /// Completions are not shown automatically again for the same name.
  func dismiss() {
    if let completions = self.completions {
      self.dismissedLocation = completions.range.location
    }
    self.cancelAutomaticCompletion()
    self.hide()
  }

  private func makeContainer() -> UIView {
    let hosting = UIHostingController(rootView: CompletionList(model: self.model))
    hosting.view.backgroundColor = .clear
    hosting.view.translatesAutoresizingMaskIntoConstraints = true
    hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    hosting.view.layer.cornerRadius = 10
    hosting.view.layer.cornerCurve = .continuous
    hosting.view.clipsToBounds = true
    if #available(iOS 16.4, *) {
      hosting.safeAreaRegions = []
    }
    let container = UIView()
    container.backgroundColor = .clear
    container.layer.shadowColor = UIColor.black.cgColor
    container.layer.shadowOpacity = 0.22
    container.layer.shadowRadius = 12
    container.layer.shadowOffset = CGSize(width: 0, height: 4)
    let border = UIView()
    border.translatesAutoresizingMaskIntoConstraints = true
    border.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    border.isUserInteractionEnabled = false
    border.layer.cornerRadius = 10
    border.layer.cornerCurve = .continuous
    border.layer.borderWidth = 1.0 / (container.traitCollection.displayScale > 0
                                      ? container.traitCollection.displayScale : 2)
    border.layer.borderColor = UIColor.separator.cgColor
    container.addSubview(hosting.view)
    container.addSubview(border)
    self.hosting = hosting
    self.container = container
    return container
  }

  /// Closes the popup. The tap still has its usual effect, e.g. on a button or for moving the
  /// cursor.
  @objc private func tappedOutside(_ recognizer: UITapGestureRecognizer) {
    self.dismiss()
  }

  // MARK: - Placement

  /// The height of the documentation of `item` below a list of the given width, including the
  /// divider above it
  private func documentationHeight(for item: CompletionItem?, width: CGFloat) -> CGFloat {
    guard let item else {
      return 0
    }
    let action = self.model.documentationAction?(item)
    if let cached = self.documentationHeightCache, cached.item == item,
       cached.width == width, cached.hasButton == (action != nil) {
      return cached.height
    }
    let area = CompletionList.documentationArea(item, width: width, action: action)
    let size = UIHostingController(rootView: area)
      .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
    let height = 1 + ceil(size.height)
    self.documentationHeightCache = (item, width, action != nil, height)
    return height
  }

  /// Returns the frame of the popup in window coordinates for showing `completions`, or `nil`
  /// if there is not enough room next to the name: the popup needs at least `minRows` rows, and
  /// one line of text next to the name must stay visible. The number of rows and the
  /// documentation are reduced to what fits. If `keepsSide` is true, the popup does not move
  /// from above to below the name, or vice versa, if there is room for it.
  private func frame(for completions: LispCompletions,
                     in textView: CodeEditorTextView,
                     window: UIWindow,
                     keepsSide: Bool) -> CGRect? {
    guard let start = textView.position(from: textView.beginningOfDocument,
                                        offset: completions.range.location) else {
      return nil
    }
    let room = CompletionRoom.available(for: textView, in: window)
    var caret = textView.convert(textView.caretRect(for: start), to: window)
    let lineHeight = textView.font?.lineHeight ?? caret.height
    if caret.height < 1 {
      caret.size.height = lineHeight
    }
    // The name must be visible
    guard room.insetBy(dx: -1, dy: -1).contains(CGPoint(x: caret.minX, y: caret.midY)) else {
      return nil
    }
    let below = room.maxY - caret.maxY - Self.gap - Self.margin
    let above = caret.minY - room.minY - Self.gap - Self.margin
    let minimum = CGFloat(Self.minRows) * Self.rowHeight
    // There needs to be room for the minimum number of rows and a line of context
    let fitsBelow = below >= minimum + lineHeight
    let fitsAbove = above >= minimum + lineHeight
    guard fitsBelow || fitsAbove else {
      return nil
    }
    // Determine the height of the full popup
    let count = completions.items.count
    let rows = min(count, Self.maxRows)
    let width = min(Self.maxWidth, room.width - 2 * Self.margin)
    let documentation = self.documentationHeight(for: self.model.selectedItem, width: width)
    let full = CGFloat(rows) * Self.rowHeight + documentation
    // The console is at the bottom of the screen: its popup is shown above the input. In an
    // editor, the popup is shown below the name if it fits there, like on macOS.
    let placeAbove: Bool
    if keepsSide && (self.isAbove ? fitsAbove : fitsBelow) {
      placeAbove = self.isAbove
    } else if textView.textStorageDelegate.console {
      placeAbove = fitsAbove || !fitsBelow
    } else {
      placeAbove = !(fitsBelow && (below >= full || below >= above)) && fitsAbove
    }
    let space = placeAbove ? above : below
    self.isAbove = placeAbove
    // Reduce the documentation, then the rows to what fits; after a long press, reduce the rows
    // first if this makes enough room for the documentation
    let minRows = min(Self.minRows, rows)
    let rowsWithDocumentation = min(rows, Int((space - documentation) / Self.rowHeight))
    let showDocumentation = documentation > 0 &&
                            (full <= space ||
                             self.prefersDocumentation && rowsWithDocumentation >= minRows)
    let visibleRows = showDocumentation ? rowsWithDocumentation
                                        : max(minRows, min(rows, Int(space / Self.rowHeight)))
    let height = CGFloat(visibleRows) * Self.rowHeight + (showDocumentation ? documentation : 0)
    self.model.visibleRows = visibleRows
    self.model.showDocumentation = showDocumentation
    self.model.width = width
    // The names of the completions are aligned with the name being completed
    var x = caret.minX - Self.rowInset - Self.badgeSize - 8
    x = max(room.minX + Self.margin, min(x, room.maxX - Self.margin - width))
    let y = placeAbove ? caret.minY - Self.gap - height : caret.maxY + Self.gap
    return CGRect(x: x, y: y, width: width, height: height)
  }

  // MARK: - Updating

  /// Shows completions automatically after a pause in typing, if this is enabled.
  private func scheduleAutomaticCompletion() {
    self.cancelAutomaticCompletion()
    guard let textView = self.textView,
          textView.suggestsCompletions,
          textView.usesCompletionPopup else {
      return
    }
    let item = DispatchWorkItem { [weak self] in
      guard let self, let textView = self.textView, textView.isFirstResponder,
            !self.isVisible,
            let completions = textView.lispCompletions(explicitly: false) else {
        return
      }
      // Not again for a name whose completions were closed with Escape
      if let location = self.dismissedLocation {
        if location == completions.range.location {
          return
        }
        self.dismissedLocation = nil
      }
      _ = self.show(completions, explicitly: false)
    }
    self.automaticWorkItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.automaticDelay, execute: item)
  }

  private func cancelAutomaticCompletion() {
    self.automaticWorkItem?.cancel()
    self.automaticWorkItem = nil
  }

  /// Updates the list after the current event, e.g. after the text or the selection changed.
  private func scheduleRefresh() {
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

  /// Updates the list for the name in front of the cursor. The list is hidden if the cursor is
  /// not in the name whose completions are shown anymore.
  private func refresh() {
    guard let shown = self.completions, let textView = self.textView else {
      return
    }
    guard let completions = textView.lispCompletions(explicitly: self.explicitly),
          completions.range.location == shown.range.location else {
      self.hide()
      return
    }
    _ = self.show(completions, explicitly: self.explicitly)
  }

  // MARK: - Choosing a completion

  /// Moves the selection by `delta` rows, wrapping around at the ends.
  func moveSelection(by delta: Int) {
    let count = self.model.items.count
    guard count > 0 else {
      return
    }
    self.model.selected = (self.model.selected + delta + count) % count
    self.relayout()
  }

  /// Moves the selection by `delta` rows, stopping at the ends.
  func moveSelection(clampedBy delta: Int) {
    let count = self.model.items.count
    guard count > 0 else {
      return
    }
    self.model.selected = max(0, min(count - 1, self.model.selected + delta))
    self.relayout()
  }

  /// Selects the completion at `index` and shows its documentation.
  private func select(_ index: Int) {
    guard self.model.items.indices.contains(index) else {
      return
    }
    self.model.selected = index
    self.prefersDocumentation = true
    self.relayout()
  }

  /// Resizes the popup, e.g. after the documentation of the selected completion changed.
  private func relayout() {
    guard let completions = self.completions else {
      return
    }
    _ = self.show(completions, explicitly: self.explicitly, keepsSide: true)
  }

  /// Replaces the name being completed with the given completion, or with the selected one.
  func accept(_ item: CompletionItem? = nil) {
    guard let completions = self.completions,
          let item = item ?? self.model.selectedItem,
          let textView = self.textView else {
      return
    }
    self.cancelAutomaticCompletion()
    self.hide()
    textView.replace(completions.range, with: item.name)
  }

  // MARK: - Keyboard

  @objc private func keyboardChanged(_ notification: Notification) {
    self.layoutDidChange()
  }
}

extension CompletionPopup: UIGestureRecognizerDelegate {

  /// Taps on the popup are handled by the popup.
  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                         shouldReceive touch: UITouch) -> Bool {
    guard self.isVisible, let container = self.container else {
      return false
    }
    return !container.bounds.contains(touch.location(in: container))
  }

  /// A tap outside of the popup is also handled by the view that was tapped.
  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                         shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
    return true
  }
}

///
/// The room for showing completions. Completions are only shown if enough of the code or of
/// the console output stays visible next to them; the room is counted in lines, so that it
/// follows the font size:
///
///   - The strip needs its own height plus 3 lines of code in an editor, or plus 1 line of
///     output in the console.
///   - The popup needs its minimum height plus 2 lines of code in an editor (the line of the
///     name and one more), or plus 1 line of output in the console.
///
/// It also keeps track of the frame of the keyboard.
///
final class CompletionRoom: NSObject {

  /// Posted after the frame of the keyboard changed
  static let keyboardChanged = Notification.Name("CompletionRoom.keyboardChanged")

  /// Tracks the keyboard; this needs to exist before the keyboard is shown the first time.
  static let shared = CompletionRoom()

  /// The frame of the keyboard in screen coordinates, including its accessory views, or `nil`
  /// if the keyboard is hidden
  private(set) var keyboardFrame: CGRect? = nil

  private override init() {
    super.init()
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(keyboardFrameChanged(_:)),
                       name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
    center.addObserver(self, selector: #selector(keyboardFrameChanged(_:)),
                       name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
    center.addObserver(self, selector: #selector(keyboardFrameChanged(_:)),
                       name: UIResponder.keyboardDidShowNotification, object: nil)
    center.addObserver(self, selector: #selector(keyboardWillHide(_:)),
                       name: UIResponder.keyboardWillHideNotification, object: nil)
  }

  @objc private func keyboardFrameChanged(_ notification: Notification) {
    if let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
      self.keyboardFrame = frame
    }
    NotificationCenter.default.post(name: Self.keyboardChanged, object: nil)
  }

  /// This notification is also sent if only the system keyboard goes away, e.g. when the user
  /// starts typing with a hardware keyboard, while the extended keyboard stays at the bottom of
  /// the screen.
  @objc private func keyboardWillHide(_ notification: Notification) {
    let screen = notification.object as? UIScreen ?? UIScreen.main
    if let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
       Self.covers(frame, bottomOf: screen) {
      self.keyboardFrame = frame
    } else {
      self.keyboardFrame = nil
    }
    NotificationCenter.default.post(name: Self.keyboardChanged, object: nil)
  }

  /// Does `window` share the screen with another app?
  static func sharesScreen(_ window: UIWindow) -> Bool {
    return window.bounds.width < window.screen.bounds.width - 1 ||
           window.bounds.height < window.screen.bounds.height - 1
  }

  /// Does the last reported frame of the keyboard cover the bottom edge of the screen of
  /// `window`? Otherwise, it does not tell where the keyboard is:
  ///
  ///   - If the device is rotated or folded while the app is in the background, the frame may be
  ///     outdated or a mixture of the old and the new one. A hidden keyboard, which was below
  ///     the screen, would then cover the text.
  ///   - If only the extended keyboard is shown, the frame may be the one of the hidden system
  ///     keyboard below the screen.
  static func keyboardCoversBottom(of window: UIWindow) -> Bool {
    guard let keyboard = Self.shared.keyboardFrame else {
      return false
    }
    return Self.covers(keyboard, bottomOf: window.screen)
  }

  private static func covers(_ keyboard: CGRect, bottomOf screen: UIScreen) -> Bool {
    let bottom = screen.bounds.maxY
    return keyboard.minY < bottom - 1 && keyboard.maxY > bottom - 1
  }

  /// Does `keyboardTop(in:)` use the layout guide of the keyboard instead of the frame from the
  /// keyboard notifications? The guide also moves while the user drags the keyboard down.
  static func usesLayoutGuide(in window: UIWindow) -> Bool {
    return Self.sharesScreen(window) || !Self.keyboardCoversBottom(of: window)
  }

  /// The top of the keyboard in the coordinates of `window`, or `nil` if no keyboard covers
  /// the bottom of the window
  static func keyboardTop(in window: UIWindow) -> CGFloat? {
    // With a hardware keyboard, the position of the keyboard is not reported reliably
    if let top = ExtendedKeys.topWithoutKeyboard(in: window) {
      return top
    }
    guard let keyboard = Self.shared.keyboardFrame else {
      return nil
    }
    // If the screen is shared with another app, the keyboard notifications might only report
    // the frame of the extended keyboard, as if it was at the bottom of the screen
    let frame = window.convert(keyboard, from: window.screen.coordinateSpace)
    if let view = window.rootViewController?.view {
      let guide = view.convert(view.keyboardLayoutGuide.layoutFrame, to: window)
      // Without a keyboard, the guide covers the bottom safe area
      let isShown = guide.height > 0 &&
                    guide.minY < window.bounds.maxY - window.safeAreaInsets.bottom - 1
      // After folding a device, the frame can also be too low. While the keyboard is dragged
      // down, the guide is below the frame.
      if isShown && (Self.usesLayoutGuide(in: window) || guide.minY < frame.minY - 1) {
        return guide.minY
      }
      if !Self.keyboardCoversBottom(of: window) {
        return nil
      }
    }
    guard frame.width > 0, frame.height > 0,
          frame.minY < window.bounds.maxY, frame.maxY > window.bounds.minY else {
      return nil
    }
    return frame.minY
  }

  /// The on-screen keyboard is at least this high. The shortcuts bar of an iPad and the extended
  /// keyboard of an iPhone, which are shown with a hardware keyboard, are less high.
  private static let minOnScreenKeyboardHeight = CGFloat(150)

  /// Is the on-screen keyboard shown on the screen of `window`, as opposed to only the shortcuts
  /// bar or the extended keyboard?
  static func showsOnScreenKeyboard(in window: UIWindow) -> Bool {
    let top: CGFloat
    if !Self.usesLayoutGuide(in: window), let keyboard = Self.shared.keyboardFrame {
      // This frame does not change while the user drags the keyboard down
      top = keyboard.minY
    } else if let keyboardTop = Self.keyboardTop(in: window) {
      top = window.convert(CGPoint(x: 0, y: keyboardTop), to: window.screen.coordinateSpace).y
    } else {
      return false
    }
    return window.screen.bounds.maxY - top >= Self.minOnScreenKeyboardHeight
  }

  /// The view of the view controller showing `textView`
  private static func controllerView(for textView: UIView) -> UIView? {
    var responder: UIResponder? = textView
    while let next = responder?.next, !(next is UIViewController) {
      responder = next
    }
    return (responder?.next as? UIViewController)?.view
  }

  /// The part of `window` used by the view controller showing `textView`, in window
  /// coordinates. This is not the whole window if console and editor are shown side by side.
  static func paneFrame(for textView: UIView, in window: UIWindow) -> CGRect {
    guard let view = Self.controllerView(for: textView) else {
      return window.bounds
    }
    let frame = window.bounds.intersection(view.convert(view.bounds, to: window))
    return frame.isEmpty ? window.bounds : frame
  }

  /// The part of `window` between the bars of the view controller showing `textView`, in
  /// window coordinates
  static func safeFrame(for textView: UIView, in window: UIWindow) -> CGRect {
    if let view = Self.controllerView(for: textView) {
      return window.bounds.intersection(
               view.convert(view.safeAreaLayoutGuide.layoutFrame, to: window))
    }
    return window.bounds.inset(by: window.safeAreaInsets)
  }

  /// The room in which completions can be placed, in window coordinates: the part of the
  /// screen between the bars of the view controller showing the text view and the keyboard.
  /// In an editor, it is also limited to the visible part of the text view.
  static func available(for textView: CodeEditorTextView, in window: UIWindow) -> CGRect {
    var room = Self.safeFrame(for: textView, in: window)
    if !textView.textStorageDelegate.console {
      room = room.intersection(textView.convert(textView.bounds, to: window))
    }
    if let top = Self.keyboardTop(in: window), top < room.maxY {
      room.size.height = max(0, top - room.minY)
    }
    return room
  }

  /// Is there enough room for showing completions in `textView` with the popup or with the
  /// strip? `stripShown` tells whether the strip is currently shown; in the console, it pushes
  /// the input line up.
  static func suffices(for textView: CodeEditorTextView, popup: Bool, stripShown: Bool) -> Bool {
    guard let window = textView.window else {
      return false
    }
    let line = textView.font?.lineHeight ?? 16
    let room = Self.available(for: textView, in: window)
    let minimum = popup ? CGFloat(CompletionPopup.minRows) * CompletionPopup.rowHeight
                        : CompletionStrip.height
    if !popup && Self.keyboardTop(in: window) == nil {
      // The strip is shown above the keyboard
      return false
    }
    if textView.textStorageDelegate.console {
      // The output above the input line needs to stay visible
      var output = textView.convert(textView.bounds, to: window).minY - room.minY
      if !popup && stripShown {
        output += CompletionStrip.height
      }
      return output >= minimum + line
    } else {
      return room.height >= minimum + (popup ? 2 : 3) * line
    }
  }
}
