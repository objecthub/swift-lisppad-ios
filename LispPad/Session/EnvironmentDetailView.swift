//
//  EnvironmentDetailView.swift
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

import SwiftUI
import LispKit
import MarkdownKit

struct EnvironmentDetailView: View {
  let symbol: Symbol

  /// The documentation of the symbol: the quick help for its documentation string in the
  /// session, followed by the documentation of every library that defines it
  let documentation: Block?
  
  var body: some View {
    ScrollView(.vertical) {
      MarkdownText(self.documentation)
        .padding(16)
    }
    .navigationBarTitleDisplayMode(.inline)
    .navigationTitle(self.symbol.identifier)
  }
}

struct DocumentationNotAvailable: View {
  let title: String
  
  var body: some View {
    VStack {
      Image(systemName: "lightbulb.slash")
        .resizable()
        .scaledToFit()
        .frame(width: 40)
      Text("Documentation")
      Text("not available")
    }
    .navigationBarTitleDisplayMode(.inline)
    .navigationTitle(self.title)
  }
}
