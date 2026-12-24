//
//  EnvironmentManager.swift
//  LispPad
//
//  Created by Matthias Zenger on 19/03/2021.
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
import Combine
import LispKit

final class EnvironmentManager: ObservableObject {
  @Published var bindings: [Symbol] = []
  
  func firstBinding(prefix: String) -> Int {
    let bindings = self.bindings
    var lo = 0
    var hi = bindings.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if bindings[mid].identifier < prefix {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    return lo
  }
  
  func add(symbol: Symbol) {
    _ = EnvironmentManager.insert(symbol: symbol, into: &self.bindings)
  }
  
  private static func insert(symbol: Symbol, into bindings: inout [Symbol]) -> Bool {
    let identifier = symbol.identifier
    var lo = 0
    var hi = bindings.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if bindings[mid].identifier < identifier {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    if lo < bindings.count && bindings[lo].identifier == identifier {
      return false
    } else {
      bindings.insert(symbol, at: lo)
      return true
    }
  }
  
  func reset() {
    self.bindings.removeAll()
  }

  /// Returns the bound symbol with the given identifier, or `nil` if there is none. The
  /// bindings are sorted, so this is a binary search.
  func symbol(named identifier: String) -> Symbol? {
    var lo = 0
    var hi = self.bindings.count - 1
    while lo <= hi {
      let mid = (lo + hi) / 2
      let current = self.bindings[mid].identifier
      if current < identifier {
        lo = mid + 1
      } else if identifier < current {
        hi = mid - 1
      } else {
        return self.bindings[mid]
      }
    }
    return nil
  }
}
