/// --- The Kairo Project ------------------ Extras/KaTAR/Version.hh ------- ///
///
///   The version ktextract reports.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

#pragma once

// build.py links the version into every tool and says so with
// KAIRO_VERSION_EXTERN; a plain compile of the sources has none.
#if defined(KAIRO_VERSION_EXTERN)
extern "C" const char *kairo_version_cstr() noexcept;
inline const char *ktextract_version() noexcept { return kairo_version_cstr(); }
#else
inline const char *ktextract_version() noexcept { return "unknown"; }
#endif
