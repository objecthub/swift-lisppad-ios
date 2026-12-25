//
//  CodeEditorTextView.swift
//  LispPad
//
//  Created by Matthias Zenger on 28/03/2021.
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
import GameController
import MarkdownKit

class CodeEditorTextView: UITextView, UIEditMenuInteractionDelegate {

  /// The width of the gutter
  static let gutterWidth: CGFloat = 31.0

  /// The gutter bezier path
  static let gutterPath: UIBezierPath = UIBezierPath(rect:
                                          CGRect(x: 0.0, y: 0.0,
                                                 width: CodeEditorTextView.gutterWidth,
                                                 height: CGFloat.greatestFiniteMagnitude))

  /// Direct access to the text storage delegate
  let textStorageDelegate: CodeEditorTextStorageDelegate

  /// Action executed when "define" is selected from the input menu and the selected
  /// identifier has documentation.
  let defineAction: ((Block) -> Void)?

  /// Returns the quick help for a name bound outside of the text, e.g. in the session of the
  /// console. If this is `nil`, quick help is available for the definitions of the Scheme
  /// program in the text.
  var externalDefinitionHelp: ((String) -> DefinitionHelp?)? = nil

  /// Returns the completions of a name typed in the console from the bindings of the session.
  /// Without this, names are completed with the definitions of the program in the text.
  var externalCompletions: ((String) -> [CompletionItem])? = nil

  /// Can names be completed at the moment? The console disables this while a program is running,
  /// i.e. also when the input is read by the program and is not a command.
  var completionsEnabled = true {
    didSet {
      guard self.completionsEnabled != oldValue else {
        return
      }
      if self.completionsEnabled {
        self.updateCompleteKey()
      } else {
        // This closes the completions after the current event
        self.completionSelectionDidChange()
        // Do not let the Complete key flicker for commands that only take a moment
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
          self?.updateCompleteKey()
        }
      }
    }
  }

  /// The popup listing the completions of the name in front of the cursor
  private(set) lazy var completionPopup: CompletionPopup = {
    let popup = CompletionPopup()
    popup.textView = self
    return popup
  }()

  /// The strip listing the completions of the name in front of the cursor above the keyboard
  private(set) lazy var completionStrip: CompletionStrip = {
    let strip = CompletionStrip()
    strip.textView = self
    return strip
  }()

  /// The space at the bottom of the text taken by the completion strip; the editor adds it to
  /// the inset at the bottom of its content
  private(set) var completionStripInset: CGFloat = 0

  /// Called when the completion strip is shown (with its height) or hidden (with 0). The
  /// console moves its input line up while the strip is shown. The second parameter is true if
  /// the strip is hidden because the keyboard is going away.
  var onCompletionStripChange: ((CGFloat, Bool) -> Void)? = nil

  /// The size of the text view when the Complete key was last updated
  private var completeKeySize: CGSize = .zero

  /// The top-level definitions of the program in the text, together with the generation of the
  /// text for which they were determined
  private var cachedDefinitions: (generation: Int, definitions: [SchemeDefinition])? = nil
  
  /// Action executed when "return" is pressed on a hardware keyboard. It returns false if
  /// "return" should insert a new line instead.
  let returnAction: (() -> Bool)?
  
  /// Returns true if the returnAction should be used
  let customReturn: () -> Bool
  
  /// Show line numbers?
  private var internalShowLineNumbers: Bool
  
  /// Highlight current line?
  private var internalHighlightCurrentLine: Bool

  /// When was the last syntax highlighting settings change?
  var syntaxHighlightingUpdate: Date

  let keyboard: CodeEditorKeyboard

  /// Removes the keys of the extended keyboard if they are still not needed shortly after
  var keysRemoval: DispatchWorkItem? = nil

  var highlightCurrentLine: Bool {
    get {
      return self.internalHighlightCurrentLine
    }
    set(newVal) {
      if self.internalHighlightCurrentLine != newVal {
        let lm = self.layoutManager as! CodeEditorLayoutManager
        lm.highlightCurrentLine = newVal
        self.internalHighlightCurrentLine = newVal
        self.setNeedsDisplay()
      }
    }
  }
  
  var showLineNumbers: Bool {
    get {
      return self.internalShowLineNumbers
    }
    set(newVal) {
      if self.internalShowLineNumbers != newVal {
        let lm = self.layoutManager as! CodeEditorLayoutManager
        lm.showLineNumbers = newVal
        self.internalShowLineNumbers = newVal
        if newVal {
          self.textContainer.exclusionPaths = [Self.gutterPath]
        } else {
          self.textContainer.exclusionPaths.removeAll()
        }
        self.setNeedsDisplay()
      }
    }
  }

  /// All character ranges of the current search term that should be highlighted.
  private var internalSearchHighlightRanges: [NSRange] = []

  var searchHighlightRanges: [NSRange] {
    get {
      return self.internalSearchHighlightRanges
    }
    set(newVal) {
      if self.internalSearchHighlightRanges != newVal {
        let lm = self.layoutManager as! CodeEditorLayoutManager
        let oldVal = self.internalSearchHighlightRanges
        lm.searchHighlightRanges = newVal
        self.internalSearchHighlightRanges = newVal
        // The text (and the search highlights drawn in its background) is rendered into
        // tiles which get cached, also for parts of the document that are currently not
        // visible. `setNeedsDisplay` only affects the text view itself, but not those
        // tiles, so without invalidating the display of both the old and the new match
        // ranges explicitly, stale highlights would reappear when scrolling.
        let length = self.textStorage.length
        for range in oldVal + newVal {
          let range = NSIntersectionRange(range, NSRange(location: 0, length: length))
          if range.length > 0 {
            lm.invalidateDisplay(forCharacterRange: range)
          }
        }
        self.setNeedsDisplay()
        self.searchMatchCountChanged?(newVal.count)
      }
    }
  }

  /// Invoked whenever the number of active search highlight matches changes, including
  /// transitions to/from zero (e.g. the search term being cleared or having no matches),
  /// so observers (the match count overlay) can stay in sync without polling.
  var searchMatchCountChanged: ((Int) -> Void)?

  /// The search pattern currently being highlighted (an empty term means no highlighting).
  private(set) var searchPattern = SearchPattern(term: "",
                                                 caseSensitive: true,
                                                 regularExpression: false)

  /// The search term currently being highlighted (empty means no highlighting).
  var searchTerm: String {
    return self.searchPattern.term
  }

  /// Pending debounced recompute, either from live typing in the search field or from
  /// a document edit (see `debounceRecompute(after:)`).
  private var searchHighlightWorkItem: DispatchWorkItem? = nil

  /// Debounce delay for live edits to the search term. Short enough to feel responsive,
  /// but long enough that fast typing settles into a single clean recompute + redraw
  /// instead of many overlapping ones. Without this, each keystroke synchronously
  /// recomputed and redrew immediately -- and since `drawBackground` gets invoked once
  /// per visible tile rather than once per view, a keystroke landing in between two of
  /// those tile redraws could leave part of the screen showing the previous search
  /// term's highlights and the rest showing the new term's, all in the same frame.
  private static let liveTypingDebounce: TimeInterval = 0.2

  /// Debounce delay for recomputing after a document edit (see `textViewDidChange`).
  private static let documentEditDebounce: TimeInterval = 0.4

  /// Cancels any pending recompute and schedules a new one, so a later call always
  /// supersedes an earlier one instead of them racing to apply their results out of order.
  private func debounceRecompute(after delay: TimeInterval) {
    self.searchHighlightWorkItem?.cancel()
    let workItem = DispatchWorkItem { [weak self] in
      self?.recomputeSearchHighlights()
    }
    self.searchHighlightWorkItem = workItem
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
  }

  /// Updates the search term/case-sensitivity used for live match highlighting and
  /// schedules a debounced recompute if either changed (see `liveTypingDebounce`).
  /// Clearing the term (search field closed, or its text cleared) is handled outside
  /// the debounce and applied immediately -- turning highlighting off should never
  /// wait, and leaving a pending clear in flight risks it being superseded/lost by a
  /// later, unrelated call before it fires, leaving stale highlights visible once the
  /// user scrolls to a part of the document that hadn't been redrawn since.
  func setSearchHighlight(pattern: SearchPattern) {
    guard self.searchPattern != pattern else {
      return
    }
    self.searchPattern = pattern
    if pattern.term.isEmpty {
      self.searchHighlightWorkItem?.cancel()
      self.searchHighlightWorkItem = nil
      self.recomputeSearchHighlights()
    } else {
      self.debounceRecompute(after: Self.liveTypingDebounce)
    }
  }

  /// Schedules a debounced recompute of the search highlights after a document edit
  /// (see `documentEditDebounce`).
  func scheduleSearchHighlightRecompute() {
    guard !self.searchTerm.isEmpty else {
      return
    }
    self.debounceRecompute(after: Self.documentEditDebounce)
  }

  /// Forces an immediate recompute of search highlights against the current text,
  /// cancelling any pending debounced recompute, regardless of whether `searchTerm`
  /// itself changed. Call this right after the text view's text has been replaced
  /// wholesale (e.g. switching documents, or a programmatic replace-all) -- the
  /// character offsets of any previously computed ranges are no longer valid for the
  /// new text, and neither `setSearchHighlight(pattern:)` (guarded on the
  /// term actually changing) nor the edit-driven debounce (which only fires for
  /// interactive typing, not programmatic text replacement) would otherwise refresh them.
  func refreshSearchHighlights() {
    self.searchHighlightWorkItem?.cancel()
    self.searchHighlightWorkItem = nil
    self.recomputeSearchHighlights()
  }

  private func recomputeSearchHighlights() {
    self.searchHighlightRanges = self.searchPattern.matchRanges(in: self.text as NSString)
  }

  var codingFont: UIFont {
    get {
      let lm = self.layoutManager as! CodeEditorLayoutManager
      return lm.codingFont
    }
    set(newFont) {
      let lm = self.layoutManager as! CodeEditorLayoutManager
      if !lm.codingFont.isEqual(newFont) {
        lm.codingFont = newFont
        self.setNeedsDisplay()
      }
    }
  }

  var codingTextColor: UIColor {
    get {
      let lm = self.layoutManager as! CodeEditorLayoutManager
      return lm.codingTextColor
    }
    set(newColor) {
      let lm = self.layoutManager as! CodeEditorLayoutManager
      if !lm.codingTextColor.isEqual(newColor) {
        lm.codingTextColor = newColor
        self.setNeedsDisplay()
      }
    }
  }

  var codingBorderColor: UIColor = .lightGray {
    didSet {
      self.setNeedsDisplay()
    }
  }

  var codingBackgroundColor: UIColor = .secondarySystemBackground {
    didSet {
      self.setNeedsDisplay()
    }
  }

  /// When false, this view (and its subviews) is excluded from hit-testing, so touches
  /// within its bounds pass through to whatever else is presented above it -- e.g. a
  /// `Menu` popup anchored to an adjacent button whose bottom-most item can otherwise
  /// overlap this text view, which would win the touch and place the cursor instead of
  /// the menu item registering. SwiftUI's own `.allowsHitTesting(_:)` modifier does not
  /// propagate into a `UIViewRepresentable`'s wrapped UIKit view, hence this override.
  var allowsHitTesting: Bool = true

  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    guard self.allowsHitTesting else {
      return nil
    }
    return super.hitTest(point, with: event)
  }

  init(frame: CGRect,
       console: Bool,
       editorType: FileExtensions.EditorType,
       docManager: DocumentationManager,
       defineAction: ((Block) -> Void)? = nil,
       returnAction: (() -> Bool)? = nil,
       customReturn: @escaping () -> Bool = { false }) {
    let ts = NSTextStorage()
    let td = CodeEditorTextStorageDelegate(console: console,
                                           editorType: editorType,
                                           docManager: docManager)
    let lm = CodeEditorLayoutManager(console: console)
    let tc = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude,
                                          height: CGFloat.greatestFiniteMagnitude))
    tc.widthTracksTextView = true
    if lm.showLineNumbers {
      tc.exclusionPaths = [Self.gutterPath]
    }
    lm.addTextContainer(tc)
    ts.addLayoutManager(lm)
    ts.delegate = td
    self.textStorageDelegate = td
    self.internalShowLineNumbers = lm.showLineNumbers
    self.internalHighlightCurrentLine = lm.highlightCurrentLine
    self.syntaxHighlightingUpdate = UserSettings.standard.syntaxHighlightingUpdate
    self.defineAction = defineAction
    self.returnAction = returnAction
    self.customReturn = customReturn
    self.keyboard = makeCodeEditorKeyboard(console: console, editorType: editorType)
    super.init(frame: frame, textContainer: tc)
    lm.textView = self
    self.backgroundColor = .clear
    self.contentMode = .redraw
    // Whether the extended keyboard is shown can depend on a hardware keyboard being
    // connected. The GameController framework discovers keyboards asynchronously (also
    // the ones connected at launch), so the keyboard needs to be set up again whenever
    // a hardware keyboard connects or disconnects.
    NotificationCenter.default.addObserver(self,
                                           selector: #selector(hardwareKeyboardChanged),
                                           name: .GCKeyboardDidConnect,
                                           object: nil)
    NotificationCenter.default.addObserver(self,
                                           selector: #selector(hardwareKeyboardChanged),
                                           name: .GCKeyboardDidDisconnect,
                                           object: nil)
    ExtendedKeys.register(self)
    // The room for completions depends on the keyboard
    _ = CompletionRoom.shared
    NotificationCenter.default.addObserver(self,
                                           selector: #selector(keyboardFrameChanged),
                                           name: CompletionRoom.keyboardChanged,
                                           object: nil)
  }

  @objc private func keyboardFrameChanged(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      if let self {
        // There might be space for more or fewer keys, e.g. after rotating the device
        self.keyboard.setup(for: self)
        self.updateCompleteKey()
      }
    }
  }

  @objc private func hardwareKeyboardChanged(_ notification: Notification) {
    // Defer the update so that `GCKeyboard.coalesced` reflects the change, and to make
    // sure it happens on the main thread
    DispatchQueue.main.async { [weak self] in
      if let self {
        self.keyboard.setup(for: self)
        // Without a hardware keyboard, the popup is not used on small screens, and with a
        // hardware keyboard, the strip is not used
        if self.usesCompletionPopup {
          self.completionStrip.hide()
        } else {
          self.completionPopup.hide()
        }
        self.updateCompleteKey()
      }
    }
  }

  required init(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /* DOES NOT WORK! Why?

  private lazy var codeEditorTokenizer = CodeEditorTextTokenizer(textInput: self)

  override var tokenizer: UITextInputTokenizer {
    return self.codeEditorTokenizer
  }
  */
  
  override var keyCommands: [UIKeyCommand]? {
    if self.completionPopup.isVisible {
      // The keys for choosing a completion take precedence over the keys of the text view,
      // also over Return executing the input of the console
      return self.completionKeyCommands + (super.keyCommands ?? [])
    } else if self.completesNames && self.usesCompletionPopup {
      // Tab shows the completions of a partially typed name or inserts a tab
      let tab = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(handleTab))
      tab.wantsPriorityOverSystemBehavior = true
      if self.customReturn() {
        return (super.keyCommands ?? []) + [
          tab,
          UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(handleReturn))
        ]
      }
      return (super.keyCommands ?? []) + [tab]
    } else if self.customReturn() {
      if let commands = super.keyCommands {
        return commands + [
          UIKeyCommand(input: "\r", 
                       modifierFlags: [],
                       action: #selector(handleReturn))
        ]
      } else {
        return [
          UIKeyCommand(input: "\r", 
                       modifierFlags: [],
                       action: #selector(handleReturn))
        ]
      }
    } else {
      return super.keyCommands
    }
  }
  
  override func insertText(_ text: String) {
    super.insertText(text)
    self.completionPopup.textTyped(text)
    self.completionStrip.textTyped(text)
  }

  override func deleteBackward() {
    super.deleteBackward()
    self.completionPopup.textTyped("")
  }

  override var contentOffset: CGPoint {
    didSet {
      if self.contentOffset != oldValue {
        self.completionPopup.layoutDidChange()
      }
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    self.completionPopup.layoutDidChange()
    self.completionStrip.layoutDidChange()
    if self.bounds.size != self.completeKeySize {
      self.completeKeySize = self.bounds.size
      self.updateCompleteKey()
    }
  }

  @discardableResult
  override func becomeFirstResponder() -> Bool {
    let became = super.becomeFirstResponder()
    if became {
      DispatchQueue.main.async { [weak self] in
        self?.updateCompleteKey()
      }
      // If only the extended keyboard is shown, there might be no notification once it is in
      // its place
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
        self?.updateCompleteKey()
      }
    }
    return became
  }

  @discardableResult
  override func resignFirstResponder() -> Bool {
    let resigned = super.resignFirstResponder()
    if resigned {
      self.completionPopup.textViewDidResign()
      self.completionStrip.textViewDidResign()
    }
    return resigned
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    if self.window == nil {
      self.completionPopup.textViewDidResign()
      self.completionStrip.textViewDidResign()
    }
  }

  @objc private func handleReturn() {
    if let action = self.returnAction {
      self.textStorage.removeAttribute(.backgroundColor,
                                       range: NSRange(location: 0, length: self.textStorage.length))
      // Insert a new line like a typed Return; the delegate may indent the new line
      if !action(),
         self.delegate?.textView?(self, shouldChangeTextIn: self.selectedRange,
                                  replacementText: "\n") ?? true {
        self.insertText("\n")
      }
    }
  }
  
  override func draw(_ rect: CGRect) {
    if self.showLineNumbers,
       let context: CGContext = UIGraphicsGetCurrentContext() {
      let bounds = self.bounds
      context.setFillColor(self.codingBackgroundColor.cgColor)
      context.fill(CGRect(x: bounds.origin.x,
                          y: bounds.origin.y,
                          width: CodeEditorTextView.gutterWidth,
                          height: bounds.size.height))
      context.setStrokeColor(self.codingBorderColor.cgColor);
      context.setLineWidth(0.2);
      context.stroke(CGRect(x: bounds.origin.x + CodeEditorTextView.gutterWidth - 0.8,
                            y: bounds.origin.y,
                            width: 0.2,
                            height: bounds.height))
      self.layoutManager.drawBackground(forGlyphRange: NSRange(location: 0, length: 0),
                                        at: CGPoint(x: 0, y: 8))
    }
    super.draw(rect)
  }

  func selectedName(for range: NSRange? = nil) -> String? {
    let range = self.nameRange(for: range)
    guard case 1...50 = range.length else {
      return nil
    }
    let name = self.textStorage.attributedSubstring(from: range)
                               .string
                               .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
    return name.isEmpty ? nil : name
  }

  func nameRange(for range: NSRange? = nil) -> NSRange {
    if let range = range {
      return range
    } else {
      let range = self.selectedRange
      return range.length == 0 ? TextFormatter.nameRange(in: self.text as NSString,
                                                         at: range.location) : range
    }
  }

  @objc func keyboardButtonPressed(_ sender: UIButton) {
    switch sender.tag {
      case KeyTag.complete.rawValue:
        self.requestCompletions()
      case KeyTag.toggleKeyboard.rawValue:
        self.keyboard.toggleKeyboard(for: self)
        self.updateCompleteKey()
      case KeyTag.plus.rawValue:
        self.insertText("+")
      case KeyTag.dash.rawValue:
        self.insertText("-")
      case KeyTag.times.rawValue:
        self.insertText("*")
      case KeyTag.quote.rawValue:
        self.insertText("'")
      case KeyTag.doubleQuote.rawValue:
        self.insertText("\"")
      case KeyTag.parenLeft.rawValue:
        self.insertText("(")
      case KeyTag.parenRight.rawValue:
        self.insertText(")")
      case KeyTag.equals.rawValue:
        self.insertText("=")
      case KeyTag.exclamation.rawValue:
        self.insertText("!")
      case KeyTag.question.rawValue:
        self.insertText("?")
      case KeyTag.bracket.rawValue:
        self.insertText(">")
      case KeyTag.hash.rawValue:
        self.insertText("#")
      case KeyTag.backquote.rawValue:
        self.insertText("`")
      case KeyTag.underscore.rawValue:
        self.insertText("_")
      case KeyTag.indent.rawValue:
        self.indent()
      case KeyTag.undent.rawValue:
        self.outdent()
      case KeyTag.comment.rawValue:
        self.comment()
      case KeyTag.uncomment.rawValue:
        self.uncomment()
      case KeyTag.cursorLeft.rawValue:
        self.moveCursor(direction: .left)
      case KeyTag.cursorRight.rawValue:
        self.moveCursor(direction: .right)
      case KeyTag.cursorUp.rawValue:
        self.moveCursor(direction: .up)
      case KeyTag.cursorDown.rawValue:
        self.moveCursor(direction: .down)
      case KeyTag.undo.rawValue:
        self.undoManager?.undo()
      case KeyTag.redo.rawValue:
        self.undoManager?.redo()
      default:
        self.resignFirstResponder()
    }
  }
  
  private enum CursorDirection {
    case left, right, up, down
  }
  
  private func moveCursor(direction: CursorDirection) {
    let currentPosition = self.selectedRange.location
    var newPosition: Int?
    switch direction {
      case .left:
        if currentPosition > 0 {
          newPosition = currentPosition - 1
        }
      case .right:
        if currentPosition < self.text.count {
          newPosition = currentPosition + 1
        }
      case .up:
        if let position = self.position(from: self.beginningOfDocument, offset: currentPosition),
           let targetPosition = self.position(from: position, in: .up, offset: 1) {
          newPosition = self.offset(from: self.beginningOfDocument, to: targetPosition)
        }
      case .down:
        if let position = self.position(from: self.beginningOfDocument, offset: currentPosition),
           let targetPosition = self.position(from: position, in: .down, offset: 1) {
          newPosition = self.offset(from: self.beginningOfDocument, to: targetPosition)
        }
    }
    if let newPosition = newPosition {
      self.selectedRange = NSRange(location: newPosition, length: 0)
      if self.position(from: self.beginningOfDocument, offset: newPosition) != nil {
        self.scrollRangeToVisible(NSRange(location: newPosition, length: 0))
      }
    }
  }
  
  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    switch action {
      case  #selector(UIResponderStandardEditActions.toggleBoldface(_:)),
            #selector(UIResponderStandardEditActions.toggleItalics(_:)),
            #selector(UIResponderStandardEditActions.toggleUnderline(_:)),
            #selector(UIResponderStandardEditActions.decreaseSize(_:)),
            #selector(UIResponderStandardEditActions.increaseSize(_:)),
            #selector(UIResponderStandardEditActions.makeTextWritingDirectionRightToLeft(_:)),
            #selector(UIResponderStandardEditActions.makeTextWritingDirectionLeftToRight(_:)):
        return false
      default:
        return super.canPerformAction(action, withSender: sender)
    }
  }
  
  override func editMenu(for textRange: UITextRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
    var editMenu: UIMenu? = nil
    var shareMenu: UIMenu? = nil
    for elem in suggestedActions {
      if let menu = elem as? UIMenu {
        if menu.identifier == UIMenu.Identifier("com.apple.menu.standard-edit") {
          editMenu = menu
        } else if menu.identifier == UIMenu.Identifier("com.apple.menu.share") {
          shareMenu = menu
        }
      }
    }
    var actions: [UIMenuElement] = []
    if let editMenu {
      actions.append(editMenu)
    }
    if self.selectedRange.length == 0,
       self.completesNames,
       !self.completionStrip.isVisible,
       self.hasRoomForCompletions,
       self.lispCompletions(explicitly: true) != nil {
      actions.append(UIAction(title: "Complete",
                              image: UIImage(systemName: "arrow.right.to.line")) { [weak self] _ in
        self?.requestCompletions()
      })
    }
    if self.defineAction != nil,
       let name = self.selectedName(),
       self.textStorageDelegate.docManager.hasDocumentation(for: name) ||
         self.definitionHelp(for: name) != nil {
      actions.append(UIAction(title: "Define",
                              image: UIImage(systemName: "questionmark")) { [weak self] action in
        self?.define()
      })
    }
    if self.text.count > 0 {
      actions.append(UIMenu(identifier: UIMenu.Identifier("net.objecthub.lisppad.shift"),
                            options: .displayInline,
                            children: [
        UIAction(title: "Indent",
                 image: UIImage(systemName: "increase.indent")) { [weak self] action in
          self?.indent()
        },
        UIAction(title: "Outdent",
                 image: UIImage(systemName: "decrease.indent")) { [weak self] action in
          self?.outdent()
        },
        UIAction(title: "Comment",
                 image: UIImage(systemName: "text.bubble")) { [weak self] action in
          self?.comment()
        },
        UIAction(title: "Uncomment",
                 image: UIImage(systemName: "bubble.left")) { [weak self] action in
          self?.uncomment()
        }
      ]))
    }
    if let shareMenu {
      actions.append(shareMenu)
    }
    return UIMenu(children: actions)
  }

  func define() {
    guard let action = self.defineAction,
          let name = self.selectedName(),
          let documentation = self.textStorageDelegate.docManager.documentation(
                                for: name, definition: self.definitionHelp(for: name)) else {
      return
    }
    self.completionStrip.documentationWillShow()
    self.completionPopup.hide()
    action(documentation)
  }

  /// The top-level definitions of the Scheme program in the text. They are only determined
  /// again after the text changed.
  func programDefinitions() -> [SchemeDefinition] {
    let generation = self.textStorageDelegate.textGeneration
    if let cached = self.cachedDefinitions, cached.generation == generation {
      return cached.definitions
    }
    let definitions = SchemeDefinitionScanner.definitions(in: self.textStorage.string as NSString)
    self.cachedDefinitions = (generation, definitions)
    return definitions
  }

  /// The quick help for the definition of `name` in the program or the session, or `nil` if
  /// there is none. Quick help shows it before the library documentation of `name`. Only
  /// definitions with a documentation string have quick help.
  func definitionHelp(for name: String) -> DefinitionHelp? {
    let help: DefinitionHelp?
    if let external = self.externalDefinitionHelp {
      help = external(name)
    } else if !self.textStorageDelegate.console && self.textStorageDelegate.editorType == .scheme {
      help = DefinitionHelp.program(self.programDefinitions(), name: name,
                                    text: self.textStorage.string as NSString)
    } else {
      help = nil
    }
    return help?.documentation == nil ? nil : help
  }

  func indent() {
    let selRange = TextFormatter.indent(textView: self, with: " ")
    self.selectedRange = selRange
    if let delegate = self.delegate as? ConsoleEditorTextViewDelegate {
      delegate.text = self.textStorage.string
      delegate.selectedRange = selRange
    }
  }

  func outdent() {
    if let selRange = TextFormatter.outdent(textView: self, with: " ") {
      self.selectedRange = selRange
      if let delegate = self.delegate as? ConsoleEditorTextViewDelegate {
        self.selectedRange = selRange
        delegate.text = self.textStorage.string
        delegate.selectedRange = selRange
      }
    }
  }

  func comment() {
    let selRange = TextFormatter.indent(textView: self, with: ";")
    self.selectedRange = selRange
    if let delegate = self.delegate as? ConsoleEditorTextViewDelegate {
      delegate.text = self.textStorage.string
      delegate.selectedRange = selRange
    }
  }

  func uncomment() {
    if let selRange = TextFormatter.outdent(textView: self, with: ";") {
      self.selectedRange = selRange
      if let delegate = self.delegate as? ConsoleEditorTextViewDelegate {
        delegate.text = self.textStorage.string
        delegate.selectedRange = selRange
      }
    }
  }
}

///
/// Completing names
///
extension CodeEditorTextView {

  /// Are names completed in this text view? Only names in Scheme code are completed, and in the
  /// console only while a command is entered.
  var completesNames: Bool {
    return self.completionsEnabled &&
           (self.textStorageDelegate.console || self.textStorageDelegate.editorType == .scheme)
  }

  /// Are completions shown with the popup? Otherwise, they are shown with the strip above the
  /// keyboard.
  var usesCompletionPopup: Bool {
    return CompletionPopup.isUsed(for: self)
  }

  /// Is there enough room for showing completions next to the text?
  var hasRoomForCompletions: Bool {
    let popup = self.usesCompletionPopup
    return CompletionRoom.suffices(for: self,
                                   popup: popup,
                                   stripShown: !popup && self.completionStrip.isVisible)
  }

  /// Shows the completions of the name in front of the cursor, e.g. for the Complete key or the
  /// Complete item of the edit menu. If they are shown already, they are closed.
  func requestCompletions() {
    if self.usesCompletionPopup {
      self.completionStrip.hide()
      if self.completionPopup.isVisible {
        self.completionPopup.dismiss()
      } else {
        self.completionPopup.show(explicitly: true)
      }
    } else {
      self.completionPopup.hide()
      if self.completionStrip.isVisible {
        self.completionStrip.dismiss()
      } else {
        self.completionStrip.show(explicitly: true)
      }
    }
  }

  /// Called after the text changed.
  func completionTextDidChange() {
    self.completionPopup.textDidChange()
    self.completionStrip.textDidChange()
  }

  /// Called after the selection changed.
  func completionSelectionDidChange() {
    self.completionPopup.selectionDidChange()
    self.completionStrip.selectionDidChange()
  }

  /// Called when the completion strip is shown (with its height) or hidden (with 0). The text
  /// of an editor gets an inset at the bottom, so that the cursor does not end up behind the
  /// strip.
  func completionStripDidChange(height: CGFloat, withKeyboard: Bool = false) {
    if let onChange = self.onCompletionStripChange {
      onChange(height, withKeyboard)
    } else if !self.textStorageDelegate.console {
      let delta = height - self.completionStripInset
      self.completionStripInset = height
      var inset = self.contentInset
      inset.bottom = max(0, inset.bottom + delta)
      self.contentInset = inset
      self.verticalScrollIndicatorInsets.bottom = inset.bottom
      if delta > 0 {
        self.scrollRangeToVisible(self.selectedRange)
      }
    }
    self.updateCompleteKey()
  }

  /// The inset needed at the bottom of the text of an editor, so that it is neither covered by
  /// the keyboard nor by the completion strip. The bottom safe area is not included, because it
  /// is added by the system.
  var bottomInsetForKeyboard: CGFloat {
    guard let window = self.window, let top = CompletionRoom.keyboardTop(in: window) else {
      return self.completionStripInset
    }
    let covered = self.convert(self.bounds, to: window).maxY - top
    return max(0, covered - self.safeAreaInsets.bottom) + self.completionStripInset
  }

  /// Returns the action showing the documentation of `name`, or `nil` if there is none.
  func documentationAction(for name: String) -> (() -> Void)? {
    guard self.defineAction != nil,
          self.textStorageDelegate.docManager.hasDocumentation(for: name) ||
            self.definitionHelp(for: name) != nil else {
      return nil
    }
    return { [weak self] in
      // The documentation is shown below the completions otherwise
      self?.completionStrip.documentationWillShow()
      self?.completionPopup.hide()
      guard let self, let action = self.defineAction,
            let documentation = self.textStorageDelegate.docManager.documentation(
                                  for: name, definition: self.definitionHelp(for: name)) else {
        return
      }
      action(documentation)
    }
  }

  /// Dims the Complete key of the extended keyboard if there is not enough room for showing
  /// completions.
  func updateCompleteKey() {
    guard self.isFirstResponder else {
      return
    }
    self.keyboard.setCompleteKey(enabled: self.completesNames && self.hasRoomForCompletions,
                                 for: self)
  }

  /// Are completions shown automatically while typing a name?
  var suggestsCompletions: Bool {
    return self.completesNames &&
           (self.textStorageDelegate.console ? UserSettings.standard.consoleSuggestCompletions
                                             : UserSettings.standard.editorSuggestCompletions)
  }

  /// Returns the completions of the name in front of the cursor, or `nil` if there are none.
  /// There are only completions if at least one character of the name was typed; unless
  /// `explicitly` is true, at least two, and there are none if the name is the only completion
  /// of itself. Names in strings and comments are not completed.
  func lispCompletions(explicitly: Bool) -> LispCompletions? {
    guard self.completesNames, self.markedTextRange == nil else {
      return nil
    }
    let selection = self.selectedRange
    let cursor = selection.location
    let str = self.textStorage.string as NSString
    guard selection.length == 0, cursor <= str.length else {
      return nil
    }
    let range = TextFormatter.nameRange(in: str, at: cursor, moveRight: false)
    guard range.length > 1 || (explicitly && range.length > 0),
          range.location + range.length == cursor else {
      return nil
    }
    // The name must end at the cursor
    if cursor < str.length && !TextFormatter.isNameDelimiter(str.character(at: cursor)) {
      return nil
    }
    // Names in strings and comments are not completed
    if TextFormatter.lexicalContext(before: range.location + 1, in: self) != .code {
      return nil
    }
    let prefix = str.substring(with: range)
    let local: [CompletionItem]
    if let external = self.externalCompletions {
      local = external(prefix)
    } else {
      local = self.programDefinitions().compactMap { definition in
        // The name being typed is not a completion
        guard definition.range.location != range.location,
              definition.name.hasPrefix(prefix) else {
          return nil
        }
        return CompletionItem(name: definition.name,
                              kind: definition.kind,
                              signature: definition.signature,
                              documentation: definition.documentation.map {
                                Docstring.summary($0, limit: 400)
                              },
                              source: .program)
      }
    }
    let docManager = self.textStorageDelegate.docManager
    let items = LispCompletions.merge(prefix: prefix,
                                      local: local,
                                      documented: docManager.completion(for: prefix),
                                      describe: { docManager.completionItem(for: $0) })
    // A fully typed name is not a completion of itself unless there are other completions
    guard !items.isEmpty,
          explicitly || items.count > 1 || items[0].name != prefix else {
      return nil
    }
    return LispCompletions(range: range, prefix: prefix, items: items)
  }

  /// Replaces the text in `range` with `name` like typing it, so that it can be undone.
  func replace(_ range: NSRange, with name: String) {
    guard let start = self.position(from: self.beginningOfDocument, offset: range.location),
          let end = self.position(from: start, offset: range.length),
          let textRange = self.textRange(from: start, to: end),
          self.delegate?.textView?(self, shouldChangeTextIn: range,
                                   replacementText: name) ?? true else {
      return
    }
    self.replace(textRange, withText: name)
    self.undoManager?.setActionName("Completion")
    if let delegate = self.delegate as? ConsoleEditorTextViewDelegate {
      delegate.text = self.textStorage.string
      delegate.selectedRange = self.selectedRange
    }
  }

  /// The keys for choosing a completion while the popup is shown
  fileprivate var completionKeyCommands: [UIKeyCommand] {
    let commands = [
      UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [],
                   action: #selector(selectPreviousCompletion)),
      UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [],
                   action: #selector(selectNextCompletion)),
      UIKeyCommand(input: UIKeyCommand.inputPageUp, modifierFlags: [],
                   action: #selector(selectCompletionPageUp)),
      UIKeyCommand(input: UIKeyCommand.inputPageDown, modifierFlags: [],
                   action: #selector(selectCompletionPageDown)),
      UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(acceptCompletion)),
      UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [],
                   action: #selector(dismissCompletions)),
      UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(handleTab))
    ]
    for command in commands {
      command.wantsPriorityOverSystemBehavior = true
    }
    return commands
  }

  /// Tab shows the completions of a partially typed name. If there are none, or if the
  /// completions are already shown, it inserts a tab.
  @objc fileprivate func handleTab() {
    if self.completionPopup.isVisible || !self.completionPopup.show(explicitly: true) {
      self.completionPopup.hide()
      self.insertText("\t")
    }
  }

  @objc fileprivate func selectPreviousCompletion() {
    self.completionPopup.moveSelection(by: -1)
  }

  @objc fileprivate func selectNextCompletion() {
    self.completionPopup.moveSelection(by: 1)
  }

  @objc fileprivate func selectCompletionPageUp() {
    self.completionPopup.moveSelection(clampedBy: -(self.completionPopup.model.visibleRows - 1))
  }

  @objc fileprivate func selectCompletionPageDown() {
    self.completionPopup.moveSelection(clampedBy: self.completionPopup.model.visibleRows - 1)
  }

  @objc fileprivate func acceptCompletion() {
    self.completionPopup.accept()
  }

  @objc fileprivate func dismissCompletions() {
    self.completionPopup.dismiss()
  }
}
