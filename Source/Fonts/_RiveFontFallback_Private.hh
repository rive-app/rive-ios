// Copyright © 2026 Rive. All rights reserved.

#pragma once

#include <rive/text_engine.hpp>

// Gives the text engine the device's preferred languages and keeps them
// current. Call after C++ static initialization; repeat calls do nothing.
void _RiveInitializeTextLanguages();

// Makes Rive.fontFallback answer the text engine's fallback requests. A
// request goes to [legacyRequestProc] instead while the legacy RiveFont
// fallback settings choose fallback fonts (see FontFallbackChooser).
void _RiveFontFallbackInstall(
    rive::Font::FallbackRequestProc legacyRequestProc);
