//
//  ResignKeyboard.swift
//  LispPad
//
//  Created by Matthias Zenger on 26/03/2021.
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

import Combine
import SwiftUI
import UIKit


extension UIApplication {
  
  func currentUIWindow() -> UIWindow? {
    let connectedScenes = self.connectedScenes
                              .filter { $0.activationState == .foregroundActive }
                              .compactMap { $0 as? UIWindowScene }
    return connectedScenes.first?.windows.first { $0.isKeyWindow }
  }
  
  func endEditing(_ force: Bool) {
    doOnMainThreadAsync {
      self.currentUIWindow()?.endEditing(force)
    }
  }
}

private struct ResignKeyboardOnDragGesture: ViewModifier {
  let enable: Bool
  
  var dismissGesture: some Gesture {
    DragGesture(minimumDistance: 6.0, coordinateSpace: .local).onChanged { value in
      if (value.translation.height > 40.0 &&
          abs(value.translation.width) < value.translation.height * 0.6) ||
         (value.predictedEndTranslation.height > 100.0 &&
            abs(value.predictedEndTranslation.width) < value.predictedEndTranslation.height * 0.6) {
        UIApplication.shared.endEditing(true)
      }
    }
  }
  
  func body(content: Content) -> some View {
    if enable {
      content.gesture(dismissGesture)
    } else {
      content
    }
  }
}

extension View {
  func resignKeyboardOnDragGesture(enable: Bool = true) -> some View {
    return self.modifier(ResignKeyboardOnDragGesture(enable: enable))
  }
  
  @ViewBuilder func hidden(_ shouldHide: Bool) -> some View {
    switch shouldHide {
      case true:
        self.hidden()
      case false:
        self
    }
  }
}

/// Lets views determine again how much of them is covered by the keyboard whenever the keyboard
/// changed. The keyboard may still move after the last notification, in particular if a hardware
/// keyboard is used; this is why `changeCount` is incremented again once it has settled.
class KeyboardObserver: ObservableObject {
  @Published private(set) var changeCount: Int = 0

  private static let delays: [TimeInterval] = [0.1, 0.8]
  private var updates: [DispatchWorkItem] = []
  private var observers: [NSObjectProtocol] = []

  init() {
    // Tracks the frame of the keyboard
    _ = CompletionRoom.shared
    for name in [CompletionRoom.keyboardChanged, ExtendedKeys.changed] {
      self.observers.append(
        NotificationCenter.default.addObserver(forName: name,
                                               object: nil,
                                               queue: .main) { [weak self] _ in
          self?.scheduleUpdates()
        })
    }
  }

  deinit {
    self.updates.forEach { $0.cancel() }
    self.observers.forEach { NotificationCenter.default.removeObserver($0) }
  }

  private func scheduleUpdates() {
    self.updates.forEach { $0.cancel() }
    self.updates = Self.delays.map { delay in
      let update = DispatchWorkItem { [weak self] in
        self?.changeCount += 1
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: update)
      return update
    }
  }
}
