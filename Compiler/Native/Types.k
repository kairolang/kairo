/// --- The Kairo Project ------------------------------ Native/Types.k --- ///
///
///   The parts of the Native base layer that are ordinary code. The rest of
///   it (the template aliases over the C++ library, the allocation and
///   string-conversion templates, SmallFunction, the ICE entry
///   points with their caller's source_location) is in Native/Types.hh, the
///   header every remaining C++ part of Native includes.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import std::c_char

/// The thread model the compiler was built for, as `--version` prints it.
pub fn thread_model_cstr() -> unsafe *const c_char {
    eval if defined!(_WIN32) {
        return unsafe ("win32".c_ptr() as unsafe *const c_char)
    } else if defined!(__wasm32__) || defined!(__wasm64__) {
        return unsafe ("single".c_ptr() as unsafe *const c_char)
    } else {
        return unsafe ("posix".c_ptr() as unsafe *const c_char)
    }
}
