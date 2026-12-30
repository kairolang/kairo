// A register in the docs checkout gives the library reference pages their numbered form: an
// identification block, a status line and numbered clauses. The release is the one VERSION names,
// a sys page applies to the targets TIERS leaves it, and a link follows the clause it leads to.
// A page with no row in the register stops the run before anything is written.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/docs/scripts && echo 0.3.4 > %t.d/docs/VERSION
// RUN: cp %S/inputs/numbered/library-pages.json %t.d/docs/scripts/library-pages.json
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %S/inputs/numbered/Lib --docs %t.d/docs
// RUN: %FileCheck %s --match-full-lines --implicit-check-not='**' < %t.d/docs/library/std/io.mdx
// RUN: %FileCheck %s --check-prefix=INDEX < %t.d/docs/library/std/index.mdx
// RUN: %FileCheck %s --check-prefix=SYS < %t.d/docs/library/sys/fs.mdx
// RUN: rm -r %t.d/docs/library
// RUN: not python3 %S/../../../Scripts/gen_lib_docs.py --lib %S/inputs/titled --docs %t.d/docs 2>&1 | %FileCheck %s --check-prefix=ODD
// RUN: test ! -e %t.d/docs/library

// CHECK:      Document identifier: LIB-4
// CHECK-EMPTY:
// CHECK-NEXT: Issue: 1.0-w02
// CHECK-EMPTY:
// CHECK-NEXT: Date: 2026-01-03
// CHECK:      Applicability: kairo 0.3.4 to 0.3.4, wasm32-unknown-wasi
// CHECK:      Author: A. Author,
// CHECK:      Status: partly implemented (kairo 0.3.4).
// CHECK-EMPTY:
// CHECK-NEXT: ## 1 Scope
// CHECK:      ## 2 Definitions
// CHECK:      a. operating system (OS).
// CHECK-EMPTY:
// CHECK-NEXT: ## 3 Purpose
// CHECK:      ## 4 Syntax and meaning of `Counter`
// CHECK-EMPTY:
// CHECK-NEXT: ### 4.1 Declaration
// CHECK:      Counts the bytes written to the OS. `API` is no abbreviation in a code span.
// CHECK:      ### 4.2 `Counter.add`
// CHECK:      Adds `n` bytes. See [the class](/docs/library/std/io/#4-syntax-and-meaning-of-counter).
// CHECK:      Parameters:
// CHECK-EMPTY:
// CHECK-NEXT: a. `n`: the bytes written.
// CHECK:      Returns: the new count.
// CHECK:      Overflow:
// CHECK-EMPTY:
// CHECK-NEXT: \|n| is never read.
// CHECK:      EXAMPLE: A use of `Counter.add`.
// CHECK:      ## 5 Change record
// CHECK:      TABLE 1. Change record
// CHECK:      | 1.0-w02 | 2026-01-03 | 4.2 | clarification | none |
// CHECK-NEXT: | 1.0-w01 | 2026-01-02 | 1 to 5 | addition | none |

// INDEX: ## 3 Pages
// INDEX: a. [`std::io`](/docs/library/std/io/): Printing to standard output and standard error.

// SYS: Applicability: kairo 0.3.4 to 0.3.4, x86_64-linux-musl and aarch64-linux-musl and wasm32-unknown-wasi
// SYS: {{^}}Files by path.
// SYS: ## 3 Syntax and meaning
// SYS: ### 3.1 Availability
// SYS: ### 3.2 Declarations
// SYS: | [3.3](#33-open) | `open` |

// ODD: nothing written: {{.*}}library-pages.json: a page with no row, or a row with no page: sys/fs, sys/index
