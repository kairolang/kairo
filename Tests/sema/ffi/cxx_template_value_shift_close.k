// A C++ function template named through `cxx::std::` with explicit
// arguments, the last a qualified class template closing with `>>` at the
// end of the line, is the template's specialization. It was S052E at the
// comma; the spaced `> >` spelling and a type alias for the traits parsed.

ffi "c++" import "ostream"

type CT = cxx::std::char_traits<char>

fn main() -> i32 {
    var e = cxx::std::endl<char, cxx::std::char_traits<char>>
    var s = cxx::std::endl<char, cxx::std::char_traits<char> >
    var a = cxx::std::endl<char, CT>
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=error
