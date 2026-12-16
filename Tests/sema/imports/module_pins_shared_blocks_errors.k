// A name no file of a pinned module declares in the module block an import
// names is one error, whatever the number of files that open the block
// (inputs/module_pins_shared_blocks, pack_a.k and pack_b.k):
//
//   miss_path.k   `inner::nope`, both files open `inner`
//   miss_item.k   one item of a brace list; the others still bind
//   miss_block.k  the block itself is in neither file: one error for the list
//   miss_first.k  only the second file has the block, so it is the one asked
//
// A name both files declare in the block is an error as it is at top level:
// two_top.k and two_block.k differ in nothing but the block.

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S/inputs/module_pins_shared_blocks && { %kairo miss_path.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=PATH
// PATH-NOT: error [
// PATH: miss_path.k:1:21: error [R015E]: 'nope' is not declared in 'inner'
// PATH-NOT: error [
//
// RUN: cd %S/inputs/module_pins_shared_blocks && { %kairo miss_item.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ITEM
// ITEM-NOT: error [
// ITEM: miss_item.k:1:25: error [R015E]: 'nope' is not declared in module 'inner'
// ITEM-NOT: error [
//
// RUN: cd %S/inputs/module_pins_shared_blocks && { %kairo miss_block.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BLOCK
// BLOCK-NOT: error [
// BLOCK: miss_block.k:1:14: error [R015E]: 'nowhere' is not declared in module 'pack'
// BLOCK-NOT: error [
//
// RUN: cd %S/inputs/module_pins_shared_blocks && { %kairo miss_first.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=FIRST
// FIRST-NOT: error [
// FIRST: miss_first.k:1:22: error [R015E]: 'nope' is not declared in 'only_b'
// FIRST-NOT: error [
//
// RUN: cd %S/inputs/module_pins_shared_blocks && { %kairo two_top.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TOP
// TOP-DAG: two_top.k:1:1: error [R029E]: 'T' is defined in two files of module 'two', which share one namespace
// TOP-DAG: two_top.k:1:1: error [R029E]: 'same' is defined in two files of module 'two', which share one namespace
// TOP-DAG: two_top.k:1:1: error [R029E]: 'U' is defined in two files of module 'two::inner', which share one namespace
// TOP-DAG: two_top.k:1:1: error [R029E]: 'twice' is defined in two files of module 'two::inner', which share one namespace
// TOP-DAG: two_top.k:1:1: error [R016E]: ambiguous import: 'T' names more than one non-function symbol
//
// RUN: cd %S/inputs/module_pins_shared_blocks && { %kairo two_block.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=IN
// IN-DAG: two_block.k:1:1: error [R029E]: 'U' is defined in two files of module 'two::inner', which share one namespace
// IN-DAG: two_block.k:1:1: error [R029E]: 'twice' is defined in two files of module 'two::inner', which share one namespace
// IN-DAG: two_block.k:1:1: error [R016E]: ambiguous import: 'U' names more than one non-function symbol
