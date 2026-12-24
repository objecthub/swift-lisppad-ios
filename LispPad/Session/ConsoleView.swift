//
//  ConsoleView.swift
//  LispPad
//
//  Created by Matthias Zenger on 14/03/2021.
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
import UniformTypeIdentifiers

struct ConsoleView: View {
  static let logButtonColor = Color(UIColor(named: "LogSwitchColor") ??
                                      UIColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1.0))
  static let resultColor = Color(UIColor(named: "ResultColor") ??
                                   UIColor(red: 0.0, green: 0.1, blue: 0.7, alpha: 1.0))
  
  @EnvironmentObject var globals: LispPadGlobals
  @EnvironmentObject var docManager: DocumentationManager
  @EnvironmentObject var interpreter: Interpreter
  @EnvironmentObject var settings: UserSettings
  @State var dynamicHeight: CGFloat = 100

  /// The height of the completion strip above the keyboard; the input line moves up by it
  @State var completionStripHeight: CGFloat = 0

  /// Changes when the user stops dragging the keyboard; see `draggedKeyboardHeight`
  @State var keyboardDragCount: Int = 0

  /// How much too high the system places the input line while the keyboard is being hidden
  @State var excessKeyboardInset: CGFloat = 0
  @State var sentinelVisible: Bool = true
  @State var scrollToBottomRequest: Int = 0
  @State var executeMenuPresented: Bool = false
  @State var inputBuffer: String? = nil
  @State var inputHistoryIndex: Int = -1
  @State var minSeverityFilter = Severity.debug
  @State var logMessageFilter = ""
  @State var filterMessage = true
  @State var filterTag = true
  @State var redraw = false
  @State var containerTop: CGFloat = 0
  @State var visiblePageTop: CGFloat? = nil
  @State var pageShift: CGFloat = 0
  @State var viewBottom: CGFloat = 0
  @State var keyboardInsetResynced = false
  @StateObject var keyboardObserver = KeyboardObserver()
  
  let font: Font
  let action: () -> Void

  /// Returns the quick help for a binding of the session
  let definitionHelp: (String) -> DefinitionHelp?

  /// Returns the completions of a name from the bindings of the session
  let sessionCompletions: (String) -> [CompletionItem]
  
  @Binding var splitViewMode: SideBySideMode
  @ObservedObject var console: Console
  @Binding var contentBatch: Int
  @Binding var history: [String]
  @ObservedObject var state: InterpreterState
  @Binding var readingStatus: Interpreter.ReadingStatus
  @Binding var ready: Bool
  @Binding var showSheet: InterpreterView.SheetAction?
  @Binding var showModal: InterpreterView.SheetAction?
  @Binding var showCard: Bool
  @ObservedObject var cardContent: MutableBlock
  @Binding var updateConsole: ((CodeEditorTextView) -> Void)?
  @Binding var updateEditor: ((CodeEditorTextView) -> Void)?
  
  /// Space between a round button (submit, scroll-to-bottom) and the top, bottom and right
  /// edge of the slot it occupies next to the input field.
  static let buttonInset: CGFloat = 1

  /// Diameter of the round buttons (submit, scroll-to-bottom): always the height of a
  /// one-line input field minus the button's inset, so it can never grow with the field or
  /// freeze at a bad value.
  var buttonDiameter: CGFloat {
    return ConsoleEditor.singleLineHeight(font: self.settings.inputFont) - 2 * Self.buttonInset
  }

  func errorText(image: String, text: String?) -> Text {
    return text == nil ? Text("") : Text("\n") +
                                    Text(Image(systemName: image)) +
                                    Text(" " + text!)
  }
  
  func errorRow(_ text: String, _ context: ErrorContext?) -> some View {
    (Text(text).foregroundColor(.red) +
      self.errorText(image: "mappin.and.ellipse", text: context?.position) +
      self.errorText(image: "building.columns", text: context?.library) +
      self.errorText(image: "location", text: context?.stackTrace))
    .font(self.font)
    .fontWeight(.regular)
    .foregroundColor(.secondary)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .fixedSize(horizontal: false, vertical: true)
    .padding(.leading, 4)
    .contextMenu {
      Button {
        UIPasteboard.general.string = text
      } label: {
        Label("Copy Error", systemImage: "doc.on.clipboard")
      }
      Divider()
      ShareLink("Share Error", item: text)
    }
  }
  
  func consoleRow(_ entry: ConsoleOutput, width: CGFloat) -> some View {
    HStack(alignment: .top, spacing: 0) {
      if entry.isCommand {
        Text("▶︎")
          .font(self.font)
          .frame(alignment: .topLeading)
          .padding(EdgeInsets(top: 3, leading: 4, bottom: 5, trailing: 3))
      } else if entry.isError {
        Text("⚠️")
          .font(self.font)
          .frame(alignment: .topLeading)
          .padding(.leading, 2)
      }
      switch entry.kind {
        case .empty:
          Divider().frame(width: 10, height: 1)
        case .drawingResult(let drawing, let image):
          VStack(alignment: .leading, spacing: 2) {
            Text(entry.text)
              .font(self.font)
              .fontWeight(.regular)
              .foregroundColor(ConsoleView.resultColor)
              .frame(maxWidth: .infinity, alignment: .topLeading)
              .fixedSize(horizontal: false, vertical: true)
            Image(uiImage: image)
              .resizable()
              .frame(maxWidth: min(image.size.width, width * 0.98),
                     maxHeight: min(image.size.width, width * 0.98) /
                                image.size.width * image.size.height)
              .background(self.settings.consoleGraphicsBackgroundColor)
              .padding(.vertical, 4)
              .contextMenu {
                Button {
                  UIPasteboard.general.image = image
                } label: {
                  Label("Copy Image", systemImage: "doc.on.clipboard")
                }
                Divider()
                Button {
                  self.state.showProgressView = "Saving Image"
                  DispatchQueue.global(qos: .userInitiated).async {
                    var res = image
                    if let betterImage = iconImage(for: drawing,
                                                   width: 1500,
                                                   height: 1500,
                                                   scale: 4.0,
                                                   renderingWidth: 1500,
                                                   renderingHeight: 1500) {
                      res = betterImage
                    }
                    let imageManager = ImageManager()
                    _ = try? imageManager.writeImageToLibrary(res, async: true)
                    DispatchQueue.main.async {
                      self.state.showProgressView = nil
                    }
                  }
                } label: {
                  Label("Save Image", systemImage: "square.and.arrow.down")
                }
                Button {
                  self.state.showProgressView = "Printing Image"
                  DispatchQueue.global(qos: .userInitiated).async {
                    var res = image
                    if let betterImage = iconImage(for: drawing,
                                                   width: 1500,
                                                   height: 1500,
                                                   scale: 2.0,
                                                   renderingWidth: 1500,
                                                   renderingHeight: 1500) {
                      res = betterImage
                    }
                    let printInfo = UIPrintInfo(dictionary: nil)
                    printInfo.jobName = "Printing LispPad image"
                    printInfo.outputType = .general
                    DispatchQueue.main.async {
                      self.state.showProgressView = nil
                      let printController = UIPrintInteractionController.shared
                      printController.printInfo = printInfo
                      printController.printingItem = res
                      printController.present(animated: true) { _, isPrinted, error in }
                    }
                  }
                } label: {
                  Label("Print Image", systemImage: "printer")
                }
                Button {
                  self.state.showProgressView = "Sharing Image"
                  DispatchQueue.global(qos: .userInitiated).async {
                    if let betterImage = iconImage(for: drawing,
                                                   width: 1500,
                                                   height: 1500,
                                                   scale: 4.0,
                                                   renderingWidth: 1500,
                                                   renderingHeight: 1500) {
                      self.presentSheet(.shareImage(betterImage))
                    } else {
                      self.presentSheet(.shareImage(image))
                    }
                    DispatchQueue.main.async {
                      self.state.showProgressView = nil
                    }
                  }
                } label: {
                  Label("Share Image", systemImage: "square.and.arrow.up")
                }
              }
          }
          .padding(.horizontal, 4)
        case .error(let context):
          self.errorRow(entry.text, context)
        default:
          Group {
            if let displayText = entry.displayText {
              Text(displayText)
            } else {
              Text(entry.text)
            }
          }
            .font(self.font)
            .fontWeight(entry.kind == .info ? .bold : .regular)
            .foregroundColor(entry.kind == .result ? ConsoleView.resultColor :
                              (entry.kind == .output ? .secondary : .primary))
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.vertical, entry.isCommand ? 4 : (entry.kind == .output ? 1 : 0))
            .contextMenu {
              Button(action: {
                UIPasteboard.general.setValue(entry.text,
                                              forPasteboardType: UTType.utf8PlainText.identifier)
              }) {
                Label("Copy Text", systemImage: "doc.on.clipboard")
              }
              if entry.text.count <= 800 {
                Button(action: {
                  self.state.consoleInput = entry.text
                  self.state.consoleInputRange = NSRange(location: (entry.text as NSString).length,
                                                         length: 0)
                }) {
                  Label("Copy to Input", systemImage: "dock.arrow.down.rectangle")
                }
              }
              Divider()
              ShareLink("Share Text", item: entry.text)
            }
      }
    }
  }
  
  var control: some View {
    Group {
      if #available(iOS 26.0, *) {
        GlassEffectContainer(spacing: 8) {
          self.controlContent
        }
      } else {
        self.controlContent
      }
    }
    .padding(6)
  }

  private var controlContent: some View {
    HStack(alignment: .bottom, spacing: 8) {
      ConsoleEditor(text: self.$state.consoleInput,
                    selectedRange: self.$state.consoleInputRange,
                    focused: self.$state.focused,
                    calculatedHeight: self.$dynamicHeight,
                    completionStripHeight: self.$completionStripHeight,
                    update: self.$updateConsole,
                    keyboardObserver: self.keyboardObserver,
                    definitionHelp: self.definitionHelp,
                    sessionCompletions: self.sessionCompletions,
                    entersCommand: self.ready,
                    // While the submit button's long-press menu is open, its bottom-most
                    // item sits right above this field. Without this, a tap there can be
                    // stolen by the console text view (which grabs touches to place the
                    // cursor/become first responder) instead of registering as a menu
                    // selection.
                    allowsHitTesting: !self.executeMenuPresented,
                    defineAction: { block in
                      self.showCard = true
                      self.cardContent.block = block
                    },
                    returnAction: {
                      guard !self.state.consoleInput.isEmpty, self.ready ||
                              self.readingStatus == .accept else {
                        return true
                      }
                      // Return continues an input with open parentheses or one that ends in
                      // an open string literal, `|...|` symbol or block comment on a new line
                      guard !self.inputIsIncomplete else {
                        return false
                      }
                      self.inputBuffer = nil
                      self.inputHistoryIndex = -1
                      self.action()
                      return true
                    },
                    customReturn: {
                      return self.settings.consoleExecOnReturn
                    })
        .multilineTextAlignment(.leading)
        .frame(minHeight: self.dynamicHeight, maxHeight: self.dynamicHeight)
        .onAppear {
          // THIS IS A HUGE HACK (to work around a SwiftUI navigation bug)
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let shouldFocus = self.state.shouldFocus
            self.state.shouldFocus = false
            if !self.state.focused && shouldFocus {
              self.updateConsole = { textView in
                textView.becomeFirstResponder()
              }
            }
          }
        }
        .modifier(ConsoleInputBarChrome())
      // A plain Menu's presentation lifecycle (onAppear/onDisappear on its content) is not
      // reliably reported on iOS 26, which made `executeMenuPresented` -- and therefore the
      // console field's `allowsHitTesting` -- flicker or stick. Driving a `.popover` off an
      // explicit @State we set/clear ourselves (on long-press, on each row's own action, and
      // implicitly on outside-tap dismissal via the isPresented binding) is fully
      // deterministic instead.
      Image(systemName: self.executeButtonIcon)
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: self.buttonDiameter, height: self.buttonDiameter)
        .modifier(ConsoleButtonChrome(tint: self.executeButtonTint))
        .padding([.top, .bottom, .trailing], Self.buttonInset)
        .contentShape(Rectangle())
        .onTapGesture {
          guard !self.state.consoleInput.isEmpty, self.ready || self.readingStatus == .accept,
                !self.inputIsIncomplete else {
            return
          }
          self.inputBuffer = nil
          self.inputHistoryIndex = -1
          self.action()
        }
        .onLongPressGesture(minimumDuration: 0.3) {
          self.executeMenuPresented = true
        }
        .popover(isPresented: self.$executeMenuPresented) {
          self.executeMenuContents
            .presentationCompactAdaptation(.popover)
        }
    }
  }

  // Content of the submit button's long-press popover: recent command history followed
  // by a destructive "Clear Input" row, matching the layout the system Menu used to
  // produce. Each row clears `executeMenuPresented` itself after acting.
  private var executeMenuContents: some View {
    VStack(alignment: .leading, spacing: 0) {
      if self.ready && self.history.count > 0 {
        Text("COMMAND HISTORY")
          .font(.caption)
          .foregroundColor(.secondary)
          .padding(.horizontal, 24)
          .padding(.top, 12)
          .padding(.bottom, 6)
        Divider()
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(self.history.enumerated()), id: \.offset) { index, entry in
              Button {
                self.state.consoleInput = entry
                self.state.consoleInputRange = NSRange(location: (entry as NSString).length,
                                                       length: 0)
                self.executeMenuPresented = false
              } label: {
                Text(entry)
                  .font(.system(.footnote, design: .monospaced))
                  .lineLimit(2)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 12)
                  .padding(.vertical, 6)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              if index < self.history.count - 1 {
                Divider()
                  .foregroundStyle(Color.primary.opacity(0.1))
                  .padding(.leading, 8)
              }
            }
          }
        }
        .frame(maxWidth: 320, maxHeight: 320)
        Divider()
          .padding(.vertical, 4)
      }
      Button(role: .destructive) {
        self.state.consoleInput = ""
        self.executeMenuPresented = false
      } label: {
        HStack {
          Text("CLEAR INPUT")
            .font(.caption)
          Spacer()
          Image(systemName: "xmark")
            .font(.caption)
        }
      }
      .padding(.horizontal, 24)
      .padding(.top, 6)
      .padding(.bottom, 12)
    }
    .frame(width: 280)
  }

  // Which icon the execute button shows, based on interpreter/reading state.
  private var executeButtonIcon: String {
    if !self.ready && self.readingStatus == .accept {
      return self.state.consoleInput.isEmpty ? "questionmark" : "arrow.forward"
    } else if self.state.consoleInput.isEmpty {
      return "pencil"
    } else {
      return "arrow.up"
    }
  }

  // The execute button's tint, matching the same state distinctions the icon used to convey
  // via color alone (red for input requests, muted while there is nothing to submit).
  private var executeButtonTint: Color {
    if !self.ready && self.readingStatus == .accept {
      return .red
    } else if self.state.consoleInput.isEmpty {
      return Color(.systemGray3)
    } else {
      return .accentColor
    }
  }

  // Styles the console input field. On iOS 26+ it gets a Liquid Glass rounded rectangle,
  // matching the look of a system search field; on earlier versions it falls back to a
  // plain rounded box.
  private struct ConsoleInputBarChrome: ViewModifier {
    func body(content: Content) -> some View {
      if #available(iOS 26.0, *) {
        content
          .padding(.horizontal, 6)
          .glassEffect(.regular.interactive(),
                       in: RoundedRectangle(cornerRadius: 14, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
              .strokeBorder(Color.primary.opacity(0.6), lineWidth: 0.75)
          )
      } else {
        content
          .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.gray, lineWidth: 0.7)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                      .fill(Color(.systemBackground))))
      }
    }
  }

  // Styles the submit/menu button as a standalone, fully tinted Liquid Glass button on
  // iOS 26+, matching other round system glass buttons; falls back to a plain filled
  // circular button.
  private struct ConsoleButtonChrome: ViewModifier {
    let tint: Color

    func body(content: Content) -> some View {
      if #available(iOS 26.0, *) {
        content
          .glassEffect(.regular.tint(self.tint).interactive(), in: Circle())
      } else {
        content
          .background(Circle().fill(self.tint))
      }
    }
  }

  // Invisible buttons that only exist to register keyboard shortcuts. They have no
  // visual presence, so they don't need to live inside the bottom bar.
  var keyCommandButtons: some View {
    Group {
      ZStack {
        if !self.splitViewMode.isSideBySide || self.state.focused {
          Button(action: {
            guard !self.state.consoleInput.isEmpty,
                  self.ready || self.readingStatus == .accept,
                  !self.inputIsIncomplete else {
              return
            }
            self.inputBuffer = nil
            self.inputHistoryIndex = -1
            self.action()
          }) {
            EmptyView()
          }
          .keyCommand("\r", modifiers: .command, title: "Execute command")
        }
        Button(action: {
          guard !self.state.consoleInput.isEmpty, self.ready || self.readingStatus == .accept,
                !self.inputIsIncomplete else {
            return
          }
          self.inputBuffer = nil
          self.inputHistoryIndex = -1
          self.action()
        }) {
          EmptyView()
        }
        .keyCommand("\r", modifiers: [.command, .alternate], title: "Execute command")
        Button(action: {
          if self.inputHistoryIndex >= 0 &&
              self.inputHistoryIndex < self.history.count &&
              self.history[self.inputHistoryIndex] != self.state.consoleInput {
            self.inputHistoryIndex = -1
            self.inputBuffer = nil
          }
          if self.inputHistoryIndex + 1 < self.history.count {
            if self.inputBuffer == nil {
              self.inputBuffer = self.state.consoleInput
            }
            self.inputHistoryIndex += 1
            let input = self.history[self.inputHistoryIndex]
            self.state.consoleInput = input
            self.state.consoleInputRange = NSRange(location: (input as NSString).length, length: 0)
          }
        }) {
          EmptyView()
        }
        .keyCommand(UIKeyCommand.inputUpArrow, modifiers: [.command, .alternate], title: "Previous command")
        Button(action: {
          if self.inputHistoryIndex >= 0 &&
              self.inputHistoryIndex < self.history.count &&
              self.history[self.inputHistoryIndex] != self.state.consoleInput {
            self.inputHistoryIndex = -1
            self.inputBuffer = nil
          } else if self.inputHistoryIndex > 0 {
            self.inputHistoryIndex -= 1
            let input = self.history[self.inputHistoryIndex]
            self.state.consoleInput = input
            self.state.consoleInputRange = NSRange(location: (input as NSString).length, length: 0)
          } else if self.inputHistoryIndex == 0 {
            self.state.consoleInput = self.inputBuffer ?? ""
            self.state.consoleInputRange =
            NSRange(location: (self.state.consoleInput as NSString).length, length: 0)
            self.inputHistoryIndex = -1
            self.inputBuffer = nil
          }
        }) {
          EmptyView()
        }
        .keyCommand(UIKeyCommand.inputDownArrow, modifiers: [.command, .alternate], title: "Next command")
        Button(action: {
          if self.state.consoleTab > 0 {
            self.state.consoleTab = (self.state.consoleTab + 2) % 3
          }
        }) {
          EmptyView()
        }
        .keyCommand(UIKeyCommand.inputLeftArrow, modifiers: [.command, .alternate], title: "Previous view")
        Button(action: {
          if self.state.consoleTab < 2 {
            self.state.consoleTab = (self.state.consoleTab + 1) % 3
          }
        }) {
          EmptyView()
        }
        .keyCommand(UIKeyCommand.inputRightArrow, modifiers: [.command, .alternate], title: "Next view")
        Button(action: { self.state.consoleTab = 0 }) {
          EmptyView()
        }
        .keyCommand("l", modifiers: [.command, .alternate], title: "Show log")
        Button(action: { self.state.consoleTab = 1 }) {
          EmptyView()
        }
        .keyCommand("i", modifiers: [.command, .alternate], title: "Show interpreter")
        Button(action: { self.state.consoleTab = 2 }) {
          EmptyView()
        }
        .keyCommand("c", modifiers: [.command, .alternate], title: "Show canvas")
      }
      ZStack {
        if self.state.focused {
          Button(action: self.selectExpression) {
            EmptyView()
          }
          .keyCommand("e", modifiers: .command, title: "Select expression")
        }
        if self.state.focused {
          Button(action: self.defineIdentifier) {
            EmptyView()
          }
          .keyCommand("d", modifiers: .command, title: "Define identifier")
        }
        Button(action: self.switchAcross) {
          EmptyView()
        }
        .keyCommand("s", modifiers: .command, title: "Switch to editor")
      }
    }
    .frame(width: 0, height: 0)
  }

  /// The pages of the `TabView` extend below the bottom safe area, which makes the `TabView`
  /// position them relative to a taller frame. The resulting vertical shift depends on the
  /// orientation and the device and is the same for all pages. It is determined by measuring how
  /// far the currently visible page sits from the top of the container. Pages that are not
  /// visible are not reliably updated by the system (e.g. after a rotation), so only the
  /// visible one is measured. The measured top already includes the current shift, so
  /// correcting by the remaining distance converges after a single step instead of oscillating.
  private func measured(page: Int, top: CGFloat) {
    if self.state.consoleTab == page {
      self.visiblePageTop = top
      self.alignPages(top: top)
    }
  }

  private func alignPages(top: CGFloat) {
    let delta = self.containerTop - top
    if abs(delta) > 0.5 {
      self.pageShift += delta
    }
  }

  /// Returns true if the input of the read-eval-print loop is incomplete, i.e. it has open
  /// parentheses or ends in an open string literal, `|...|` symbol or `#|...|#` block comment,
  /// and balanced parenthesis, strings, and comments are required. Such an input is not
  /// submitted; Return continues it on a new line. This is only computed when the input is
  /// about to be submitted.
  private var inputIsIncomplete: Bool {
    return self.ready && self.settings.balancedParenthesis &&
           TextFormatter.isIncomplete(self.state.consoleInput)
  }

  var body: some View {
    GeometryReader { geo in
      self.content(coveredHeight:
                     self.coveredHeight(bottom: geo.frame(in: .global).maxY,
                                        dragCount: self.keyboardDragCount,
                                        changeCount: self.keyboardObserver.changeCount))
    }
  }

  private func content(coveredHeight: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      GeometryReader { geo in
        // The pages extend to the bottom of the screen, behind the input field and the keyboard.
        // The height is set explicitly, because it depends on the version of iOS whether the
        // `TabView` includes the bottom safe area in the height it offers to its pages (iOS 27.3
        // doesn't). The bottom insets of the pages rely on them ending at the screen's bottom.
        let pageHeight = geo.size.height + geo.safeAreaInsets.bottom
        TabView(selection: self.$state.consoleTab) {
          LogView(font: self.font,
                  state: self.state,
                  buttonDiameter: self.buttonDiameter,
                  bottomInset: geo.safeAreaInsets.bottom,
                  input: self.$state.consoleInput,
                  showSheet: self.$showSheet,
                  showModal: self.$showModal)
          .frame(height: pageHeight, alignment: .top)
          .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
            self.measured(page: 0, top: $0)
          }
          .offset(y: self.pageShift)
          .tag(0)
          VStack(alignment: .leading, spacing: 0) {
            ScrollView(.vertical, showsIndicators: true) {
              ScrollViewReader { scrollViewProxy in
                // The sentinel lives outside of the lazy stack, so that it always exists and
                // reliably reports whether the end of the console output is visible.
                VStack(alignment: .leading, spacing: 0) {
                  LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(self.console.content, id: \.id) { entry in
                      self.consoleRow(entry, width: geo.size.width)
                    }
                  }
                  Color.clear.frame(height: 4)
                    .id("consoleBottomSentinel")
                    .onScrollVisibilityChange(threshold: 0.01) { visible in
                      self.sentinelVisible = visible
                      // Only the user scrolling away stops following the output; the end
                      // moving out of view because new output got appended must not.
                      if visible {
                        self.state.consoleFollowsOutput = true
                      } else if self.state.consoleUserScrolling {
                        self.state.consoleFollowsOutput = false
                      }
                    }
                }
                .onChange(of: self.console.content) { oldValue, newValue in
                  if self.state.consoleFollowsOutput {
                    self.scrollToLastOutput(scrollViewProxy)
                  }
                }
                .onChange(of: self.contentBatch) { oldValue, newValue in
                  if self.state.consoleFollowsOutput {
                    self.scrollToLastOutput(scrollViewProxy)
                  }
                }
                .onChange(of: self.state.consoleInput) { oldValue, newValue in
                  self.scrollToLastOutput(scrollViewProxy)
                }
                .onChange(of: self.scrollToBottomRequest) { oldValue, newValue in
                  self.scrollToLastOutput(scrollViewProxy)
                }
              }
            }
            .contentMargins(.bottom, geo.safeAreaInsets.bottom, for: .scrollIndicators)
            .contentMargins(.bottom, geo.safeAreaInsets.bottom, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .onScrollPhaseChange { _, phase in
              switch phase {
                case .tracking, .interacting, .decelerating:
                  self.state.consoleUserScrolling = true
                default:
                  self.state.consoleUserScrolling = false
              }
            }
            .rememberScrollPosition(in: self.state,
                                    y: \.consoleScrollY,
                                    atBottom: \.consoleAtBottom)
          }
          .overlay(alignment: .bottomTrailing) {
            ScrollToBottomButton(visible: !self.sentinelVisible,
                                 diameter: self.buttonDiameter,
                                 bottomInset: geo.safeAreaInsets.bottom) {
              self.scrollToBottomRequest += 1
            }
          }
          .frame(height: pageHeight, alignment: .top)
          .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
            self.measured(page: 1, top: $0)
          }
          .offset(y: self.pageShift)
          .tag(1)
          CanvasPanel(bottomInset: geo.safeAreaInsets.bottom,
                      width: geo.size.width,
                      state: self.state,
                      showModal: self.$showModal)
            .frame(height: pageHeight, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
              self.measured(page: 2, top: $0)
            }
            .offset(y: self.pageShift)
            .tag(2)
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .indexViewStyle(.page(backgroundDisplayMode: .interactive))
        // .padding(.bottom, -17)
        .ignoresSafeArea(.all, edges: .bottom)
      }
      .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: {
        self.containerTop = $0
        // Moving the pages triggers a new measurement, which refines this alignment if needed.
        if let top = self.visiblePageTop {
          self.alignPages(top: top)
        }
      }
      .slideOverCard(isPresented: self.$showCard, onDismiss: {
        self.cardContent.block = nil
       }) {
        OptionalScrollView {
          MutableMarkdownText(self.cardContent, rightPadding: 26)
            .modifier(self.globals.services)
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, -10)
        }
      }
      //.resignKeyboardOnDragGesture(enable: UIDevice.current.userInterfaceIdiom != .pad)
      self.keyCommandButtons
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      self.control
        .padding(.bottom, self.completionStripHeight + coveredHeight -
                          self.excessKeyboardInset)
    }
    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: {
      self.viewBottom = $0
      // The system corrected the bottom edge itself
      if self.excessKeyboardInset != 0.0 {
        self.excessKeyboardInset = 0.0
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: CompletionRoom.keyboardChanged)) { _ in
      if CompletionRoom.shared.keyboardFrame == nil {
        self.keyboardWillHide()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: iPhoneKeyboard.dragEnded)) { _ in
      // The system may have started hiding the keyboard before the drag ended
      withAnimation(Self.keyboardHideAnimation) {
        self.keyboardDragCount += 1
      }
    }
    // Once the view's bottom edge or the focus has settled, make sure that the keyboard inset
    // SwiftUI applied to this view is still the right one.
    .task(id: [self.viewBottom, self.state.focused ? 1.0 : 0.0]) {
      try? await Task.sleep(for: .milliseconds(200))
      if !Task.isCancelled {
        self.checkKeyboardInset()
      }
    }
  }

  /// Returns the height that is missing in SwiftUI's keyboard inset. It is added below the input
  /// field, which would be covered otherwise. `bottom` is the bottom edge of this view. There are
  /// two cases in which this is not 0:
  ///
  ///   - With a hardware keyboard, the inset often does not include the keys of the extended
  ///     keyboard, or just a part of them.
  ///   - While the user drags the keyboard down, the inset does not include the extended keyboard
  ///     on iPhones.
  ///
  /// This is computed while SwiftUI lays out this view for a new keyboard inset, instead of
  /// being kept in a state. This way, the height changes together with the inset and with the
  /// same animation. `dragCount` and `changeCount` are only there to compute the height again
  /// after a drag and after the keyboard changed.
  private func coveredHeight(bottom: CGFloat, dragCount: Int, changeCount: Int) -> CGFloat {
    if let height = ExtendedKeys.coveredHeight(bottom: bottom) {
      return height
    }
    return iPhoneKeyboard.heightWhileDragged(bottom: bottom)
  }

  /// The animation with which the system hides the keyboard
  static let keyboardHideAnimation = Animation.spring(response: 0.25, dampingFraction: 1.0)

  /// Makes the input field move to its final position in a single motion when the keyboard is
  /// hidden. The system moves it slightly too high first and corrects this with a jump once
  /// the keyboard is gone.
  private func keyboardWillHide() {
    let excess = iPhoneKeyboard.excessInsetWhileHiding(bottom: self.viewBottom)
    if excess != self.excessKeyboardInset {
      withAnimation(Self.keyboardHideAnimation) {
        self.excessKeyboardInset = excess
      }
    }
  }

  /// When the first responder moves between two text views with different keyboard accessory
  /// views (e.g. when switching between the editor and the console on an iPhone), SwiftUI may
  /// end up with a keyboard inset that reserves the height of the accessory view a second time.
  /// The input field then floats above the keyboard until the next keyboard transition. This
  /// view avoids the keyboard, so its bottom edge is expected to coincide with the top edge of
  /// the keyboard's accessory view as UIKit actually laid it out. If the accessory view sits
  /// lower by exactly its own height, SwiftUI's inset is stale. Asking UIKit to lay out the
  /// input views once more makes SwiftUI measure the keyboard again. This is attempted once
  /// per out-of-sync period, so a failed attempt cannot turn into a loop.
  private func checkKeyboardInset() {
    guard UIDevice.current.userInterfaceIdiom == .phone, self.viewBottom > 0 else {
      return
    }
    let bottom = self.viewBottom
    self.updateConsole = { textView in
      guard textView.isFirstResponder,
            let accessory = textView.inputAccessoryView,
            let window = accessory.window else {
        self.keyboardInsetResynced = false
        return
      }
      // UIKit parks the accessory view off-screen while the keyboard is being dismissed, e.g.
      // when another view is pushed onto the navigation stack. That is not a stale inset.
      let frame = accessory.convert(accessory.bounds, to: nil)
      guard frame.minY < window.bounds.height,
            abs(frame.minY - bottom - frame.height) < 6.0 else {
        self.keyboardInsetResynced = false
        return
      }
      if !self.keyboardInsetResynced {
        self.keyboardInsetResynced = true
        textView.reloadInputViews()
      }
    }
  }
  
  // Scrolls the console output to its very end. Targets the dedicated
  // "consoleBottomSentinel" spacer at the tail of the LazyVStack rather than the last
  // content row's own id: anchoring `scrollTo` directly to a content row (e.g. with
  // `.bottomTrailing`) consistently undershot by a few hundred points once the ScrollView
  // started ignoring the bottom safe area, regardless of animation/timing -- scrolling to
  // a plain trailing marker instead reaches the true end reliably.
  private func scrollToLastOutput(_ proxy: ScrollViewProxy) {
    guard self.console.lastOutputId != nil else {
      return
    }
    withAnimation {
      proxy.scrollTo("consoleBottomSentinel", anchor: .bottomTrailing)
    }
  }

  private func selectExpression() {
    if let range = TextFormatter.selectEnclosingExpr(string: self.state.consoleInput as NSString,
                                                     selectedRange: self.state.consoleInputRange,
                                                     smart: true) {
      self.state.consoleInputRange = range
    }
  }
  
  private func defineIdentifier() {
    // The console's text view knows the bindings of the session
    self.updateConsole = { textView in
      textView.define()
    }
  }
  
  private func switchAcross() {
    if self.splitViewMode.isSideBySide {
      if self.state.focused {
        self.updateEditor = { textView in
          textView.becomeFirstResponder()
        }
      } else {
        self.updateConsole = { textView in
          textView.becomeFirstResponder()
        }
      }
    } else {
      withAnimation {
        self.splitViewMode.toggle()
      }
    }
  }
  
  private func presentSheet(_ action: InterpreterView.SheetAction) {
    // if UIDevice.current.userInterfaceIdiom == .pad {
      self.showModal = action
    // } else {
    //  self.showSheet = action
    // }
  }
}

/// Round button shown on top of a scroll view, in its bottom trailing corner, whenever the
/// end of the scroll view's content is not visible. The button appears only if the end stays
/// out of view for a moment, so that it doesn't flash up during auto-scrolling or transitions.
struct ScrollToBottomButton: View {
  static let showDelay: Duration = .milliseconds(500)

  let visible: Bool
  let diameter: CGFloat
  let bottomInset: CGFloat
  let action: () -> Void
  @State private var shown = false

  var body: some View {
    Button(action: self.action) {
      Image(systemName: "chevron.down")
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(Color.primary.opacity(0.8))
        .frame(width: self.diameter, height: self.diameter)
        .modifier(GlassCircle())
        // Same inset and tap area as the submit button (see `controlContent`)
        .padding([.top, .bottom, .trailing], ConsoleView.buttonInset)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Scroll to bottom")
    .padding(.trailing, 6)  // same as the submit button (see `control`)
    .padding(.bottom, self.bottomInset + 8)
    .opacity(self.shown ? 0.75 : 0)
    .allowsHitTesting(self.shown)
    .animation(.easeInOut(duration: 0.25), value: self.shown)
    .task(id: self.visible) {
      if self.visible {
        // Cancelled (and restarted) whenever `visible` changes
        try? await Task.sleep(for: Self.showDelay)
        if !Task.isCancelled {
          self.shown = true
        }
      } else {
        self.shown = false
      }
    }
  }
}

/// Liquid Glass circle background on iOS 26+, translucent material before that.
private struct GlassCircle: ViewModifier {
  func body(content: Content) -> some View {
    if #available(iOS 26.0, *) {
      content.glassEffect(.regular.interactive(), in: .circle)
    } else {
      content
        .background(.ultraThinMaterial, in: Circle())
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.1)))
    }
  }
}
