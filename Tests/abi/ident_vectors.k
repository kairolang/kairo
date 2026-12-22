// Every name of inputs/ident_names.k encodes to its line of
// inputs/ident_expected.txt: the 32 mapped characters, encoded names starting
// with a digit or "_", and seeded ASCII and non-ASCII names, some long.

import ABI::Ident::identifier
import ident_names::cases
import std

fn main() -> i32 {
    var names:   [string]
    var numbers: [u64]
    cases(&names, &numbers)
    for var i: usize = 0; i < names.size(); ++i {
        var text? = identifier(names[i], numbers[i])
        if text == null {
            std::println("refused")
        } else {
            std::println(text)
        }
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../../Compiler -I %S/inputs -o %t.exe
// RUN: %t.exe > %t.out
// RUN: diff --strip-trailing-cr %S/inputs/ident_expected.txt %t.out
