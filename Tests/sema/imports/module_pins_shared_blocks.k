// Two files of one pinned module may open one module block, and each name in
// it comes from the file that declares it: inputs/module_pins_shared_blocks/
// pack_a.k and pack_b.k both open `pack::inner`, with `f` in the first and
// `g` in the second. The other file's block, which lacks the name, adds no
// error. Overloads of one name come from both files.
//
//   path.k    one name after the block, with and without an alias
//   braces.k  names of both files in one brace list, a nested block's too
//   items.k   the block's name inside the braces
//   wild.k    every name of both files

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.path.exe
// RUN: cd %S/inputs/module_pins_shared_blocks && %kairo path.k -o %t.path.exe --cache-dir %t.d/path
// RUN: %t.path.exe | %FileCheck %s --check-prefix=PATH
// PATH: 1 20 20 3 7 1000 5
//
// RUN: rm -f %t.braces.exe
// RUN: cd %S/inputs/module_pins_shared_blocks && %kairo braces.k -o %t.braces.exe --cache-dir %t.d/braces
// RUN: %t.braces.exe | %FileCheck %s --check-prefix=BRACES
// BRACES: 1 20 3 7 100 1000
//
// RUN: rm -f %t.items.exe
// RUN: cd %S/inputs/module_pins_shared_blocks && %kairo items.k -o %t.items.exe --cache-dir %t.d/items
// RUN: %t.items.exe | %FileCheck %s --check-prefix=ITEMS
// ITEMS: 1 20 5
//
// RUN: rm -f %t.wild.exe
// RUN: cd %S/inputs/module_pins_shared_blocks && %kairo wild.k -o %t.wild.exe --cache-dir %t.d/wild
// RUN: %t.wild.exe | %FileCheck %s --check-prefix=WILD
// WILD: 1 20 3 7
