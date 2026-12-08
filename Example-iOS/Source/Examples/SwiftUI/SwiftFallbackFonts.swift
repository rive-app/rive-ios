//
//  SwiftFallbackFonts.swift
//  RiveExample
//
//  Created by David Skuza on 9/3/24.
//  Copyright © 2024 Rive. All rights reserved.
//

import SwiftUI
import RiveRuntime

struct SwiftFallbackFonts: View, DismissableView {
    var dismiss: () -> Void = {}

    @StateObject private var viewModel = RiveViewModel(fileName: "fallback_fonts", fit: .fill)
    /// The policy other examples use, restored when this one disappears.
    @State private var previousFontFallback: Rive.FontFallback?

    private var runBinding: Binding<String> {
        Binding {
            return self.viewModel.getTextRunValue("ultralight") ?? ""
        }
        set: { text in
            try? self.viewModel.setTextRunValue("ultralight", textValue: text)
            try? self.viewModel.setTextRunValue("regular", textValue: text)
            try? self.viewModel.setTextRunValue("bold", textValue: text)
            try? self.viewModel.setTextRunValue("black", textValue: text)
            self.viewModel.play()
        }
    }

    var body: some View {
        VStack() {
            viewModel.view().scaledToFit()

            Text(
                "The included Rive font only contains characters in the set A...G. Fallback font(s) will be used to draw missing characters with the correct weight."
            )
            .fixedSize(horizontal: false, vertical: /*@START_MENU_TOKEN@*/true/*@END_MENU_TOKEN@*/)
            .font(.caption)
            .padding()

            TextField("Add text with missing characters", text: runBinding)
                .textFieldStyle(.roundedBorder)
                .padding()

            Spacer().frame(maxHeight: .infinity)
        }
        .onAppear {
            // Font fallback is process-wide; save the policy used by other examples.
            // `onAppear` can run again before `onDisappear`; keep the first save
            // so that this example's own policy is never the one restored.
            if previousFontFallback == nil {
                previousFontFallback = Rive.fontFallback
            }
            let blackFont = Rive.FontFallback.Source.font(
                Rive.FontFallback.PlatformFont.systemFont(ofSize: 20, weight: .black)
            )
            Rive.fontFallback = .custom { request in
                if request.weight == .black {
                    return .prefer(blackFont)
                }
                return .prefer(.system(.init(weight: request.weight)))
            }
        }
        .onDisappear {
            if let previousFontFallback {
                Rive.fontFallback = previousFontFallback
                self.previousFontFallback = nil
            }
        }
    }
}
