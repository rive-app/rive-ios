// Copyright © 2026 Rive. All rights reserved.

import RiveRuntime
import SwiftUI

/// The postcard owns its translations and tap interactions. Swift only chooses
/// fallback fonts for the characters missing from its embedded Latin font.
@MainActor
struct FontFallbackPostcardView: View {
    @State private var previousFontFallback: Rive.FontFallback?

    var body: some View {
        AsyncRiveUIViewRepresentable {
            let worker = try await Worker()
            let file = try await RiveRuntime.File(
                source: .local("font_fallback_postcard", .main), worker: worker
            )
            return try await Rive(file: file, fit: .layout(scaleFactor: .automatic))
        }
        .navigationTitle("Postcards")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Font fallback is process-wide; save the policy used by other examples.
            // `onAppear` can run again before `onDisappear`; keep the first save
            // so that this example's own policy is never the one restored.
            if previousFontFallback == nil {
                previousFontFallback = Rive.fontFallback
            }
            Rive.fontFallback = .custom { request in
                // The postcard binds each word's language. Japanese and Chinese
                // words share Han characters; the language tells them apart.
                switch request.textLanguage?.code {
                case "ja":
                    return .prefer(.system(.init(design: .serif, weight: request.weight)))
                default:
                    return .automatic
                }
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
