// A `### Title` line of a doc comment titles the part after it, as `\par` does. It is not a
// heading of the page, and no `#` of it reaches the reader.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --lib %S/inputs/titled --docs %t.d/docs
// RUN: %FileCheck %s --implicit-check-not='### P' --implicit-check-not='### R' < %t.d/docs/library/std/io.mdx
// CHECK: {{^}}**Parameters**{{$}}
// CHECK: {{^}}**Returns**{{$}}
// CHECK: {{^}}**Overflow**{{$}}
