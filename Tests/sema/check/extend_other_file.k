// An `extend` can be written in any file where its type is visible
// (extends.mdx, Where an Extend Can Appear). inputs/extend_other_file/main.k
// extends point.k's Point (line 3) and makes it conform to show.k's Show
// (line 4), in a file that declares neither. Both blocks compile, their
// members run, and the conformance meets a generic bound.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S/inputs/extend_other_file && %kairo main.k -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 42 21 21
