// A module that declares nothing still has text on its page: a module of nothing but re-exports lists
// them without a doc comment, and the page of a template says that its operations are not listed. In
// the numbered form that text stands in the clause Syntax and meaning, which is never empty.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/docs %t.d/num/scripts && echo 0.3.4 > %t.d/num/VERSION
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --lib %S/inputs/bare/Lib --docs %t.d/docs
// RUN: %FileCheck %s < %t.d/docs/library/std/pair.mdx
// RUN: cp %S/inputs/bare/library-pages.json %t.d/num/scripts/library-pages.json
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --lib %S/inputs/bare/Lib --docs %t.d/num
// RUN: %FileCheck %s --check-prefix=NUM < %t.d/num/library/std/pair.mdx
// RUN: %FileCheck %s --check-prefix=LANES < %t.d/num/library/sys/lanes.mdx

// CHECK:      ## Re-exports
// CHECK:      pub import builtin::base::copy::{ copy, move, }
// CHECK:      Re-exported items: `copy`, `move`.

// NUM:        ## 3 Syntax and meaning
// NUM-EMPTY:
// NUM-NEXT:   ```kairo
// NUM-NEXT:   pub import builtin::base::copy::{ copy, move, }
// NUM:        ## 4 Change record

// LANES:      ## 3 Syntax and meaning
// LANES-EMPTY:
// LANES-NEXT: The operations are generated for each lane type and width and are not listed here.
// LANES:      ## 4 Change record
