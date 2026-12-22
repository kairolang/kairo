/// --- The Kairo Project --------------------------------- ABI/Stamp.k --- ///
///
/// The C++ spelling of the attribute that carries a stamp, so that no other
/// site writes it. It applies to any named declaration and generates no code,
/// and template instances inherit it.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import ABI::Tree::stop

/// The attribute on a declaration of the generated code, `text` from
/// `stamp`.
pub fn stamp_attribute(const text: string) -> string {
    need_stamp(text)
    return attribute_of("\"" + text + "\"")
}

/// The same stamp in a header other compilers read, it needs
/// `stamp_macro_definition` above it.
pub fn stamp_macro(const text: string) -> string {
    need_stamp(text)
    return "KAIRO_STAMP(\"" + text + "\")"
}

/// The macro of `stamp_macro`, empty where the compiler lacks the attribute.
pub fn stamp_macro_definition() -> string {
    var out: string
    out.push_str("#if defined(__has_attribute)\n")
    out.push_str("#if __has_attribute(external_source_symbol)\n")
    out.push_str("#define KAIRO_STAMP(stamp) ")
    out.push_str(attribute_of("stamp"))
    out.push_str(
        "\n#endif\n#endif\n#ifndef KAIRO_STAMP\n#define KAIRO_STAMP(stamp)\n#endif\n",
    )

    return out
}

/// `value` is a string literal or the parameter of the macro. `defined_in`
/// is older than the attribute's `USR` field, so more compilers read it.
priv fn attribute_of(const value: string) -> string {
    var out: string
    out.push_str("__attribute__((external_source_symbol(language=\"Kairo\", ")
    out.push_str("defined_in=")
    out.push_str(value)
    out.push_str(", generated_declaration)))")
    return out
}

/// The text is pasted into a string literal, so it holds [A-Za-z0-9_] only.
priv fn need_stamp(const text: string) {
    if text.size() == 0 {
        stop("stamp_attribute: an empty stamp")
    }

    for var i: usize = 0; i < text.size(); ++i {
        var c: u8 = text.data()[i]
        if !((c >= '0' as u8 && c <= '9' as u8)
            || (c >= 'A' as u8 && c <= 'Z' as u8)
            || (c >= 'a' as u8 && c <= 'z' as u8)
            || c == '_' as u8) {
            stop(f"stamp_attribute: byte {c as u32} at offset {i} of a stamp")
        }
    }
}
