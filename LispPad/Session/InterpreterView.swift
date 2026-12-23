//
//  InterpreterView.swift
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
import PhotosUI
import LispKit
import MarkdownKit

struct InterpreterView: View {
  
  // Navigation targets
  enum NavigationTargets: Hashable {
    case environmentBrowser
    case settings
    case fileManager
  }
  
  // Sheet identifiers
  enum SheetAction: Identifiable, Equatable {
    case loadFile
    case organizeFiles
    case shareConsole
    case shareImage(UIImage)
    case shareText(String)
    case showAbout
    case showShortcuts
    case showPDF(String, URL)
    case saveBeforeOpen(URL)
    case showDocumentation(Block)
    
    var id: Int {
      switch self {
        case .loadFile:
          return 0
        case .organizeFiles:
          return 1
        case .shareConsole:
          return 2
        case .shareImage(_):
          return 3
        case .shareText(_):
          return 4
        case .showAbout:
          return 5
        case .showShortcuts:
          return 6
        case .showPDF(_, _):
          return 7
        case .saveBeforeOpen(_):
          return 8
        case .showDocumentation(_):
          return 9
      }
    }
  }
  
  // Alert identifiers
  enum AlertAction: Identifiable {
    case abortEvaluation
    case notSaved
    case openURL(URL)
    
    private static let abortEvaluationId = UUID()
    private static let notSavedId = UUID()
    private static let openURLId = UUID()
    
    var id: UUID {
      switch self {
        case .abortEvaluation:
          return Self.abortEvaluationId
        case .notSaved:
          return Self.notSavedId
        case .openURL(_):
          return Self.openURLId
      }
    }
  }
  
  // Environment objects
  @EnvironmentObject var globals: LispPadGlobals
  @EnvironmentObject var docManager: DocumentationManager
  @EnvironmentObject var fileManager: FileManager
  @EnvironmentObject var interpreter: Interpreter
  @EnvironmentObject var histManager: HistoryManager
  @EnvironmentObject var settings: UserSettings
  
  @SwiftUI.Environment(\.containerGeometry) private var containerGeometry
  
  // Parameters
  let allowSplit: Bool
  
  // External state
  @Binding var path: NavigationPath
  @Binding var splitViewMode: SideBySideMode
  @Binding var masterWidthFraction: CGFloat
  @Binding var urlToOpen: URL?
  @Binding var updateEditor: ((CodeEditorTextView) -> Void)?
  @Binding var updateConsole: ((CodeEditorTextView) -> Void)?
  @Binding var docShown: Bool
  @ObservedObject var state: InterpreterState
  
  // Control flow
  @State var showResetActionSheet = false
  @State var showSheet: SheetAction? = nil
  @State var showModal: SheetAction? = nil
  @State var alertAction: AlertAction? = nil
  @State var showCard: Bool = false
  @StateObject var cardContent = MutableBlock()
  @State var showPhotosPicker: Bool = false
  @State var pickedPhotos: [PhotosPickerItem] = []
  
  // Views
  
  /// The highlighter for commands entered in the console, or `nil` if the console does not
  /// highlight syntax
  private var commandHighlighter: SchemeSyntaxHighlighter? {
    guard self.settings.consoleHighlightSyntax else {
      return nil
    }
    return SchemeSyntaxHighlighter(
      palette: self.settings.schemeSyntaxPalette,
      isDocumented: self.settings.consoleMarkupIdent ? self.docManager.documentationAvailable : nil)
  }

  private var keyboardShortcuts: some View {
    Button(action: {
      if !self.interpreter.isReady {
        self.alertAction = .abortEvaluation
      }
    }) {
      EmptyView()
    }
    .keyCommand("t", modifiers: .command, title: "Terminate evaluation")
  }

  @ViewBuilder private func sheetView(_ sheet: SheetAction) -> some View {
    switch sheet {
      case .loadFile:
        Open(title: "Load") { url, mutable in
          if self.interpreter.isReady {
            self.execute(url)
          }
          return true
        }
        .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
        .presentationDetents([.large])
        .modifier(self.globals.services)
      case .organizeFiles:
        Organizer()
          .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
          .presentationDetents([.large])
          .presentationDragIndicator(.visible)
          .modifier(self.globals.services)
      case .shareConsole:
        ShareSheet(activityItems: [self.interpreter.console.description as NSString])
          .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
          .presentationDetents([.medium, .large])
      case .shareImage(let image):
        ShareSheet(activityItems: [image])
          .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
          .presentationDetents([.medium, .large])
      case .shareText(let text):
        ShareSheet(activityItems: [text as NSString])
          .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
          .presentationDetents([.medium, .large])
      case .showAbout:
        AboutView()
          .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
          .presentationDragIndicator(.visible)
          .modifier(self.globals.services)
      case .showShortcuts:
        RTFTextView(Bundle.main.url(forResource: "KeyboardShortcuts", withExtension: "rtf"))
          .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
          .modifier(self.globals.services)
      case .showPDF(let name, let url):
        DocumentView(title: name, url: url)
          .modifier(self.globals.services)
      case .saveBeforeOpen(let ourl):
        SaveAs(url: self.fileManager.editorDocument?.saveAsURL,
               firstSave: self.fileManager.editorDocumentInfo.new) { url in
          self.fileManager.editorDocument?.saveFileAs(url) { newURL in
            if newURL == nil {
              self.alertAction = .notSaved
            } else {
              self.fileManager.loadEditorDocument(
                source: ourl,
                makeUntitled: false,
                action: { success in
                  if success {
                    self.switchToEditor()
                  }})
            }
          }
          return true
        }
        .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .modifier(self.globals.services)
      case .showDocumentation(let doc):
        MarkdownViewer(markdown: doc)
          .sheetPlacement(self.splitViewMode.isSideBySide ?
                          (self.splitViewMode.isSwapped ? .trailing : .leading) : .automatic)
          .presentationDragIndicator(.visible)
          .modifier(self.globals.services)
    }
  }
  
  @ViewBuilder private func programmaticSheetActionView(
                              _ sheet: Interpreter.ProgrammaticSheetAction) -> some View {
    switch sheet {
      case .share(_, let url, let onDisappear):
        ShareSheet(activityItems: [url as NSURL])
          .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
          .transition(.move(edge: .top))
          .presentationDetents([.medium, .large])
          .presentationDragIndicator(.hidden)
          .onDisappear(perform: onDisappear)
      case .open(_, let title, let directories, let onOpen, let onDisappear):
        Open(title: title, directories: directories) { url, mutable in
          return onOpen(url)
        }
        .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
        .transition(.move(edge: .top))
        .onDisappear(perform: onDisappear)
        .modifier(self.globals.services)
      case .save(_, let title, let url, let lockFolder, let onSave, let onDisappear):
        if lockFolder {
          SaveAs(title: title, url: url, firstSave: url == nil, lockFolder: lockFolder) { url in
            onSave(url)
          }
          .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
          .transition(.move(edge: .top))
          .presentationDetents([.medium, .large])
          .presentationDragIndicator(.hidden)
          .onDisappear(perform: onDisappear)
          .modifier(self.globals.services)
        } else {
          SaveAs(title: title, url: url, firstSave: url == nil, lockFolder: lockFolder) { url in
            onSave(url)
          }
          .modifier(ToolbarVerticalBehaviorModifier(disallow: MainView.disableVerticalToolbar))
          .transition(.move(edge: .top))
          .presentationDetents([.large, .medium])
          .presentationDragIndicator(.hidden)
          .onDisappear(perform: onDisappear)
          .modifier(self.globals.services)
        }
    }
  }

  // The main view
  var body: some View {
    GeometryReader { geometry in
      VStack(alignment: .leading, spacing: 0) {
        self.keyboardShortcuts
        ZStack {
          ConsoleView(
            font: settings.consoleFont,
            action: {
              let old = self.state.consoleInput
              let oldRange = self.state.consoleInputRange
              var historyUpdated = false
              self.state.consoleInput = ""
              let input: String
              if self.interpreter.isReady {
                input = InterpreterView.canonicalizeInput(old)
                self.interpreter.console.append(output: .command(input,
                                                                 highlighter: self.commandHighlighter))
                historyUpdated = self.histManager.addCommandEntry(input)
              } else {
                input = old
              }
              self.interpreter.evaluate(input) {
                DispatchQueue.main.async {
                  self.state.consoleInput = old
                  self.state.consoleInputRange = oldRange
                  // NSRange(location: (old as NSString).length, length: 0)
                  self.interpreter.console.removeLast()
                  if historyUpdated {
                    self.histManager.removeCommandEntry()
                  }
                }
              }
            },
            definitionHelp: { [weak interpreter = self.interpreter] name in
              interpreter?.definitionHelp(for: name)
            },
            sessionCompletions: { [weak interpreter = self.interpreter,
                                   docManager = self.docManager] prefix in
              interpreter?.sessionCompletions(withPrefix: prefix, docManager: docManager) ?? []
            },
            splitViewMode: self.$splitViewMode,
            console: interpreter.console,
            contentBatch: $interpreter.contentBatch,
            history: $histManager.commandHistory,
            state: self.state,
            readingStatus: $interpreter.readingStatus,
            ready: $interpreter.isReady,
            showSheet: self.$showSheet,
            showModal: self.$showModal,
            showCard: self.$showCard,
            cardContent: self.cardContent,
            updateConsole: self.$updateConsole,
            updateEditor: self.$updateEditor)
          if let header = self.state.showProgressView {
            ProgressView(header)
              .frame(width: 250, height: 120)
              .background(Color.gray.opacity(0.85))
              .foregroundColor(Color.primary)
              .cornerRadius(20)
              .zIndex(9999)
          }
        }
      }
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        self.fullToolbar
      }
      .navigationDestination(for: NavigationTargets.self) { target in
        switch target {
          case .environmentBrowser:
            EnvironmentView(envManager: interpreter.envManager,
                            hasSessionDocumentation: { [weak interpreter = self.interpreter] in
                              interpreter?.hasDocumentation($0) ?? false
                            },
                            definitionHelp: { [weak interpreter = self.interpreter] in
                              interpreter?.definitionHelp(for: $0)
                            })
          case .settings:
            PreferencesView(selectedTab: self.$state.selectedPreferencesTab)
          case .fileManager:
            FileManagerView(splitViewMode: self.splitViewMode)
              .modifier(self.globals.services)
        }
      }
      .sheet(item: self.$showModal, content: self.sheetView)
      .sheet(item: self.$interpreter.sheetAction, content: self.programmaticSheetActionView)
      .fullScreenCover(item: self.$showSheet, content: self.sheetView)
      .quickLookPreview(self.$interpreter.previewUrl)
      .photosPicker(isPresented: self.$showPhotosPicker,
                    selection: self.$pickedPhotos,
                    maxSelectionCount: self.interpreter.showPhotosPicker?.maxSelectionCount ?? 1,
                    selectionBehavior: .default,
                    matching: self.interpreter.showPhotosPicker?.matching ?? .images,
                    preferredItemEncoding: .automatic,
                    photoLibrary: .shared())
      .alert(item: self.$alertAction) { alertAction in
        switch alertAction {
          case .abortEvaluation:
            return Alert(title: Text("Terminate evaluation?"),
                         primaryButton: .cancel(),
                         secondaryButton: .destructive(Text("Terminate"), action: {
              self.interpreter.context?.evaluator.abort()
            }))
          case .notSaved:
            return Alert(title: Text("Document not saved"),
                         message: Text("Could not save the currently open document. " +
                                       "Retry saving using a different name or path."),
                         dismissButton: .default(Text("OK")))
          case .openURL(let url):
            return self.notSavedAlert(
              save: { self.showModal = .saveBeforeOpen(url) },
              discard: {
                self.fileManager.loadEditorDocument(
                  source: url,
                  makeUntitled: false,
                  action: { success in
                    if success {
                      self.switchToEditor()
                    }})
              })
        }
      }
      // Most modals in this view won't trigger if the console isn't active. Would
      // need to revisit this to make sure that long-running tasks with interactions
      // work also when the editor or other views are being displayed.
      .onChange(of: self.interpreter.showPhotosPicker) { oldValue, newValue in
        if newValue != nil {
          self.showPhotosPicker = true
          self.pickedPhotos = [.init(itemIdentifier: "___")]
        }
      }
      .onChange(of: self.pickedPhotos) { oldValue, selectedPhotos in
        if selectedPhotos.isEmpty {
          self.interpreter.showPhotosPicker?.imageManager.completeLoadImageFromLibrary()
          self.interpreter.showPhotosPicker = nil
        } else if self.interpreter.showPhotosPicker == nil ||
                    (selectedPhotos.count == 1 && selectedPhotos[0].itemIdentifier == "___") {
            // Don't do anything
        } else if self.interpreter.showPhotosPicker?.dataOnly ?? false {
          Task {
            do {
              var res: [Data?] = []
              for photo in selectedPhotos {
                res.append(try await photo.loadTransferable(type: Data.self))
              }
              self.interpreter.showPhotosPicker?
                .imageManager.completeLoadImageFromLibrary(data: res)
            } catch let e {
              self.interpreter.showPhotosPicker?
                .imageManager.completeLoadImageFromLibrary(error: e)
            }
            self.interpreter.showPhotosPicker = nil
            self.pickedPhotos = []
          }
        } else {
          Task {
            do {
              var res: [UIImage?] = []
              for photo in selectedPhotos {
                if let data = try await photo.loadTransferable(type: Data.self) {
                  res.append(UIImage(data: data))
                } else {
                  res.append(nil)
                }
              }
              self.interpreter.showPhotosPicker?
                .imageManager.completeLoadImageFromLibrary(images: res)
            } catch let e {
              self.interpreter.showPhotosPicker?
                .imageManager.completeLoadImageFromLibrary(error: e)
            }
            self.interpreter.showPhotosPicker = nil
            self.pickedPhotos = []
          }
        }
      }
      .onChange(of: self.interpreter.previewUrl) { oldValue, url in
        if url == nil, let toDeleteUrl = self.interpreter.toDeleteUrl {
          self.interpreter.toDeleteUrl = nil
          DispatchQueue.global(qos: .utility).async {
            try? Foundation.FileManager.default.removeItem(at: toDeleteUrl)
          }
        }
      }
      .onChange(of: self.interpreter.sheetAction) { oldValue, action in
        if action == nil, let toDeleteUrl = self.interpreter.toDeleteUrl {
          self.interpreter.toDeleteUrl = nil
          DispatchQueue.global(qos: .utility).async {
            try? Foundation.FileManager.default.removeItem(at: toDeleteUrl)
          }
        }
      }
      .onChange(of: self.interpreter.helpDefinition) { oldValue, definition in
        if let name = definition,
           let documentation = self.docManager.documentation(for: name) {
          self.showCard = true
          self.cardContent.block = documentation
          self.interpreter.helpDefinition = nil
        }
      }
      .onChange(of: self.interpreter.consoleTab) { oldValue, tab in
        if tab >= 0 {
          self.state.consoleTab = tab
          self.interpreter.consoleTab = -1
        }
      }
      .onChange(of: self.urlToOpen) { oldValue, optUrl in
        if let url = optUrl {
          if (self.fileManager.editorDocumentInfo.new) &&
             !(self.fileManager.editorDocument?.text.isEmpty ?? true) {
            self.alertAction = .openURL(url)
          } else {
            self.switchToEditor()
            self.fileManager.loadEditorDocument(source: url, makeUntitled: false)
          }
          DispatchQueue.main.async {
            self.urlToOpen = nil
          }
        }
      }
    }
  }
  
  @ToolbarContentBuilder
  private func leadingToolbarItemGroup(env: Bool) -> some ToolbarContent {
    ToolbarItemGroup(placement: .navigationBarLeading) {
      ToolbarControls {
        SideBySideNavigator(leftSide: true,
                            allowSplit: self.allowSplit,
                            focused: self.state.focused,
                            mode: self.$splitViewMode,
                            fraction: self.$masterWidthFraction)
        if self.interpreter.isReady {
          Menu {
            if env {
              Group {
                Button {
                  // UIApplication.shared.endEditing(true)
                  self.state.shouldFocus = self.state.focused
                  self.path.append(NavigationTargets.environmentBrowser)
                } label: {
                  Label("Environment", systemImage: "square.stack.3d.up")
                }
                .disabled(!self.docManager.initialized)
                Divider()
              }
            }
            Picker("Switch", selection: Binding(get: { self.state.consoleTab },
                                          set: { newValue in
                                                 // No `withAnimation` here: as of iOS 27, wrapping
                                                 // this assignment in an explicit animation makes
                                                 // the paged TabView below (in ConsoleView) lose
                                                 // its own page transition -- `consoleTab` still
                                                 // updates (the checkmark above moves), but the
                                                 // visible page never follows. The TabView's
                                                 // implicit transition still applies without the
                                                 // extra one from here.
                                                 self.state.consoleTab = newValue
                                               })) {
              Label("Log", systemImage: "list.bullet.rectangle.portrait").tag(0)
              Label("Console", systemImage: "terminal").tag(1)
              Label("Canvas", systemImage: "photo.stack").tag(2)
            }
            Button {
              self.showModal = .shareConsole
            } label: {
              Label("Share Console", systemImage: "square.and.arrow.up")
            }
            .disabled(self.interpreter.console.isEmpty)
            Button(role: .destructive) {
              self.interpreter.console.reset()
            } label: {
              Label("Clear Console", systemImage: "trash")
            }
            .disabled(self.interpreter.console.isEmpty)
            Button(role: .destructive) {
              self.showResetActionSheet = true
            } label: {
              Label("Reset Interpreter", systemImage: "arrow.triangle.2.circlepath")
            }
          } label: {
            Image(systemName: "terminal")
              .font(LispPadUI.toolbarFont)
          }
          .when(iOSAppOnMac: true) {
            $0.actionSheet(isPresented: self.$showResetActionSheet, content: self.resetActionSheet)
          }
        } else {
          Button(action: {
            self.alertAction = .abortEvaluation
          }) {
            Image(systemName: "stop.circle")
              .foregroundColor(Color.red)
              .font(LispPadUI.toolbarFont)
          }
        }
        Menu {
          Button {
            self.histManager.verifyFileLists()
            self.showModal = .loadFile
          } label: {
            Label("Load", systemImage: "arrow.down.document")
          }
          Button {
            let message = self.fileManager.editorDocumentInfo.new ?
              "<execute editor buffer>" :
              "<execute \"\(self.fileManager.editorDocumentInfo.title)\">"
            if UserSettings.standard.logCommands {
              SessionLog.standard.addLogEntry(severity: .info,
                                              tag: "repl/load",
                                              message: message)
            }
            self.interpreter.console.append(output: .command(message))
            self.interpreter.evaluate(self.fileManager.editorDocument?.text ?? "",
                                      url: self.fileManager.editorDocument?.fileURL)
          } label: {
            Label(self.fileManager.editorDocumentInfo.new ?
                    "Load Buffer" : "Load “\(self.fileManager.editorDocumentInfo.title)“",
                    systemImage: "menubar.arrow.down.rectangle") // "pencil"
          }
          .disabled(self.fileManager.editorDocumentInfo.editorType != .scheme)
          if self.interpreter.isReady && !self.histManager.recentlyEdited.isEmpty {
            // Divider()
            Section("LOAD RECENT FILE") {
              ForEach(self.histManager.recentlyEdited, id: \.self) { purl in
                if let url = purl.url {
                  Button(action: { self.execute(url) }) {
                    Label(url.lastPathComponent, systemImage: purl.base?.imageName ?? "folder")
                  }
                }
              }
            }
          }
        } label: {
          Image(systemName: "plus")
            .font(LispPadUI.toolbarFont)
        }
        .disabled(!self.interpreter.isReady)
      }
      .when(iOSAppOnMac: false) {
        $0.actionSheet(isPresented: self.$showResetActionSheet, content: self.resetActionSheet)
      }
    }
  }

  private func resetActionSheet() -> ActionSheet {
    return ActionSheet(title: Text("Reset"),
                       message: Text("Clear console and reset interpreter?"),
                       buttons: [.destructive(Text("Reset interpreter"), action: {
      _ = self.interpreter.reset()
    }),
                                 .destructive(Text("Reset console & interpreter"), action: {
                                   self.interpreter.console.reset()
                                   _ = self.interpreter.reset()
                                 }),
                                 .cancel()])
  }
  
  @ToolbarContentBuilder
  private var fullToolbar: some ToolbarContent {
    self.leadingToolbarItemGroup(env: true)
    ToolbarItemGroup(placement: .principal) {
      ViewThatFits(in: .horizontal) {
        Text("LispPad")
          .bold()
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
          .padding(.trailing, -6)
        /* Image("SmallLogo")
          .resizable()
          .scaledToFit()
          .frame(width: 28.0,height: 28.0)
          .padding(.bottom, -3) */
        Text("")
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
      }
    }
    ToolbarItemGroup(placement: .navigationBarTrailing) {
      ToolbarControls {
        Button {
          withAnimation(.default) {
            UIApplication.shared.endEditing(true)
            self.docShown = true
          }
        } label: {
          Image(systemName: "book")
            .font(LispPadUI.toolbarFont)
        }
        .disabled(!self.docManager.initialized)
        Menu {
          Button {
            // UIApplication.shared.endEditing(true)
            self.state.shouldFocus = self.state.focused
            self.path.append(NavigationTargets.settings)
          } label: {
            Label("Settings", systemImage: "gearshape")
          }
          Button {
            self.histManager.verifyFileLists()
            // self.showModal = .organizeFiles
            
            // UIApplication.shared.endEditing(true)
            self.state.shouldFocus = self.state.focused
            self.path.append(NavigationTargets.fileManager)
          } label: {
            Label("File Manager", systemImage: "doc.text.magnifyingglass")
          }
          Divider()
          Button {
            self.showModal = .showAbout
          } label: {
            Label("About", systemImage: "questionmark.circle")
          }
          Button {
            if let url = URL(string: "https://www.lisppad.app/applications/lisppad-go") {
              UIApplication.shared.open(url)
            }
          } label: {
            Label("Manual", systemImage: "safari")
          }
          Button {
            self.showModal = .showShortcuts
          } label: {
            Label("Keyboard Shortcuts", systemImage: "keyboard")
          }
          Button {
            if let url = self.docManager.r7rsSpec.url {
              self.showSheet = .showPDF(self.docManager.r7rsSpec.name, url)
            }
          } label: {
            Label("Language Spec", systemImage: "doc.richtext")
          }
          Button {
            if let url = self.docManager.lispPadRef.url {
              self.showSheet = .showPDF(self.docManager.lispPadRef.name, url)
            }
          } label: {
            Label("Library Reference", systemImage: "doc.richtext")
          }
        } label: {
          Image(systemName: "ellipsis")
        }
      }
    }
  }
  
  func notSavedAlert(save: @escaping () -> Void, discard: @escaping () -> Void) -> Alert {
    return Alert(title: Text("Discard or save document?"),
                 message: Text("LispPad was asked to open a new file, but the current document " +
                               "is not saved yet. Discard or save the current document?"),
                 primaryButton: .default(Text("Save"), action: save),
                 secondaryButton: .destructive(Text("Discard"), action: discard))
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
  
  private func switchToEditor() {
    withAnimation {
      self.splitViewMode.showEditor()
    }
  }
  
  private func execute(_ url: URL?) {
    if let url = url {
      let input = InterpreterView.canonicalizeInput(
                    "(load \"\(self.fileManager.canonicalPath(for: url))\")")
      if UserSettings.standard.logCommands {
        SessionLog.standard.addLogEntry(severity: .info,
                                        tag: "repl/exec",
                                        message: input)
      }
      self.interpreter.console.append(output: .command(input))
      _ = self.histManager.addCommandEntry(input)
      self.histManager.trackRecentFile(url)
      self.interpreter.load(url)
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

  static func canonicalizeInput(_ input: String) -> String {
    let str = input.trimmingCharacters(in: .whitespacesAndNewlines)
    var res = ""
    for ch in str {
      switch ch {
        case "‘":
          res += "'"
        case "“", "”", "„":
          res += "\""
        default:
          res.append(ch)
      }
    }
    return res
  }
}
