// Rule 5.1's exception for a module that is one by its pin: a file pinned to
// `pinlib::b` makes `import pinlib::b` name that module, not the declaration
// `b` of `pinlib`, so the braces of `import pinlib::{b}` stay. They stay too
// for a library named by its module.k in a directory of another name, and for
// an item whose first segments name a module. A name nothing pins loses its
// braces, and no import gains them.
//
// The program means the same before and after formatting, whether kfmt runs in
// the project or in the directory above it. A home directory that is itself a
// checkout is not walked.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/p/.git %t.d/p/one/two %t.d/p/geometry
// RUN: printf 'pub class Nested {\n    pub static fn bolt() -> i32 {\n        return 1\n    }\n}\n\n' > %t.d/p/pinlib.k
// RUN: printf 'pub fn b() -> i32 {\n    return 1\n}\n\npub fn c() -> i32 {\n    return 1\n}\n' >> %t.d/p/pinlib.k
// RUN: printf 'module pinlib::b\n\npub fn who() -> i32 {\n    return 2\n}\n' > %t.d/p/one/two/x.k
// RUN: printf 'module pinlib::Nested\n\npub fn bolt() -> i32 {\n    return 2\n}\n' > %t.d/p/one/y.k
// RUN: printf 'module pingeo\n\npub fn vec() -> i32 {\n    return 1\n}\n' > %t.d/p/geometry/module.k
// RUN: printf 'pub fn len() -> i32 {\n    return 2\n}\n' > %t.d/p/geometry/vec.k
// RUN: printf 'import pingeo::{vec}\nimport pinlib::{Nested::bolt}\n' > %t.d/p/main.k
// RUN: printf 'import pinlib::{b}\nimport pinlib::{c}\n\n' >> %t.d/p/main.k
// RUN: printf 'fn main() -> i32 {\n    return vec() + bolt() + b() + c()\n}\n' >> %t.d/p/main.k
//
// RUN: cd %t.d/p && %kairo main.k --type-check-only
// RUN: cd %t.d/p && %kfmt --stdout main.k > after.k
// RUN: %FileCheck %s < %t.d/p/after.k
// RUN: cd %t.d && %kfmt --stdout p/main.k | diff -u p/after.k -
// RUN: cp %t.d/p/after.k %t.d/p/main.k
// RUN: cd %t.d/p && %kairo main.k --type-check-only
// RUN: cd %t.d/p && %kfmt --check main.k
//
// CHECK:      import pingeo::{vec}
// CHECK-NEXT: import pinlib::{Nested::bolt}
// CHECK-NEXT: import pinlib::{b}
// CHECK-NEXT: import pinlib::c
//
// A pin never answers an anchored import, and two imports of one module stay
// two.
// RUN: printf 'import pinlib::d\nimport pinlib::e\nimport self::pinlib::{b}\n' > %t.d/p/other.k
// RUN: cd %t.d/p && %kfmt --stdout other.k | %FileCheck %s --check-prefix=PLAIN
// PLAIN:      import self::pinlib::b
// PLAIN-NEXT: import pinlib::d
// PLAIN-NEXT: import pinlib::e
//
// An item's first segments may name a module by its place alone.
// RUN: mkdir -p %t.d/p/pinkit
// RUN: printf 'pub fn bolt() -> i32 {\n    return 2\n}\n' > %t.d/p/pinkit/nest.k
// RUN: printf 'import pinkit::{nest::bolt}\n' > %t.d/p/nested.k
// RUN: cd %t.d/p && %kfmt --stdout nested.k | %FileCheck %s --check-prefix=NEST
// NEST: import pinkit::{nest::bolt}
//
// The checkout that holds a file is walked for pins, unless it is the home
// directory: then only the file's own directory is, and not even that for a
// file in the home directory itself.
// RUN: mkdir -p %t.d/dots/.git %t.d/dots/proj %t.d/dots/other
// RUN: printf 'module pinhome::b\n' > %t.d/dots/other/x.k
// RUN: printf 'import pinhome::{b}\n' > %t.d/dots/proj/main.k
// RUN: printf 'import pinhome::{b}\n' > %t.d/dots/top.k
// RUN: cd %t.d && env HOME=%t.d/nowhere %kfmt --stdout dots/proj/main.k | %FileCheck %s --check-prefix=CHECKOUT
// RUN: cd %t.d && env HOME=%t.d/dots %kfmt --stdout dots/proj/main.k | %FileCheck %s --check-prefix=HOMEDIR
// RUN: cd %t.d && env HOME=%t.d/dots %kfmt --stdout dots/top.k | %FileCheck %s --check-prefix=HOMEDIR
// CHECKOUT: import pinhome::{b}
// HOMEDIR:  import pinhome::b
