// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --allow-empty --check-prefix=DIAG
//
// The bare `module a::b` declaration in an ordinary file, not a module.k
// (bugs/Triage F27). It parses -- a newline or `;` ends it -- and, as the
// file's first declaration, it is the file's module path: this file is
// module `text::fmt` (geometry/module.k is the library side, where the pin
// names the directory).
//
// No error, for the pin or for the block form below it.

module text::fmt;

pub fn answer() -> i32 { return 42 }

module inner { pub fn one() -> i32 { return 1 } }   // the block form is unchanged

fn use_inner() -> i32 { return inner::one() + answer() }

// DIAG-NOT: error
