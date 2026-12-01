// The header check's rule for a module that declares nothing: a file of
// comments and plain imports gets no header and needs no --no-header entry.
// A file that declares something and has no header still fails unless it is
// listed, and an entry for a file that declares nothing is reported, so the
// list stays exact.

// RUN: rm -rf %t && mkdir -p %t/src/fx %t/h1 %t/h2 %t/h3
// RUN: printf '// a module with nothing in it yet\n' > %t/src/fx/empty.k
// RUN: printf '/// imports only\nimport std::io\n' > %t/src/fx/imports.k
// RUN: printf 'pub fn answer() -> i32 {\n    return 42\n}\n' > %t/src/fx/real.k
// RUN: python3 %S/../check_emitted_headers.py --headers %t/h1 --root fx=%t/src/fx \
// RUN:   -- %kairo -I %t/src -- %clangxx -std=c++23 -I %S/../../Lib | %FileCheck --check-prefix=EMPTY %s
// EMPTY: 2 file(s) declare nothing and have no header
// EMPTY-NEXT: checked 1 header(s), 0 problem(s)

// RUN: { python3 %S/../check_emitted_headers.py --headers %t/h2 --root fx=%t/src/fx --no-header fx/empty.k \
// RUN:   -- %kairo -I %t/src -- %clangxx -std=c++23 -I %S/../../Lib || true; } | %FileCheck --check-prefix=LISTED %s
// LISTED: FAIL fx/empty.k: declares nothing, so --no-header for it is redundant
// LISTED: checked 1 header(s), 1 problem(s)

// RUN: printf 'pub type Byte = u8\n' > %t/src/fx/alias.k
// RUN: { python3 %S/../check_emitted_headers.py --headers %t/h3 --root fx=%t/src/fx \
// RUN:   -- %kairo -I %t/src -- %clangxx -std=c++23 -I %S/../../Lib || true; } | %FileCheck --check-prefix=ALIAS %s
// ALIAS: FAIL fx/alias.k: no header fx/alias.hh
// ALIAS: checked 1 header(s), 1 problem(s)
