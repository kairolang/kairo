// A generated page that no source makes any more stops the library reference generator before it
// writes anything. With --delete-pages it goes; a page written by hand always stays.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/docs/library/std
// RUN: cp %S/inputs/want/library/std/io.mdx %t.d/docs/library/std/gone.mdx
// RUN: echo "by hand" > %t.d/docs/library/std/hand.mdx
// RUN: not python3 %S/../../../Scripts/gen_lib_docs.py --lib %S/inputs/Lib --docs %t.d/docs --allow-undocumented 2>&1 | %FileCheck %s
// RUN: test -f %t.d/docs/library/std/gone.mdx
// RUN: test ! -e %t.d/docs/library/std/io.mdx
// RUN: python3 %S/../../../Scripts/gen_lib_docs.py --lib %S/inputs/Lib --docs %t.d/docs --allow-undocumented --delete-pages
// RUN: test ! -e %t.d/docs/library/std/gone.mdx
// RUN: test -f %t.d/docs/library/std/hand.mdx
// RUN: test -f %t.d/docs/library/std/io.mdx
// CHECK: nothing written: no source makes these pages, and only --delete-pages deletes them: library/std/gone.mdx
