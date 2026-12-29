// A field's page entry shows its one-line default, and a one-line macro (an error set) shows
// the names it stands for. A macro over several lines and a top-level value show neither.
// This file is its own input library, under the name of a real module page.

/// An error set.
pub macro Errors! { NotFound, IoError }

/// A longer macro.
pub macro twice!(x) {
    x + x
}

/// Options.
pub struct Options {
    /// Open for reading.
    pub var read: bool = true
    /// The permission bits.
    pub var mode: u16 = 0o666
    /// No default.
    pub var size: usize
}

/// A top-level variable.
pub var counter: i32 = 7

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d/Lib/std && cp %s %t.d/Lib/std/io.k
// RUN: python3 %S/../../../Scripts/gen.py lib-docs --lib %t.d/Lib --docs %t.d/docs
// RUN: %FileCheck %s < %t.d/docs/library/std/io.mdx
// CHECK-DAG: {{^}}macro Errors! { NotFound, IoError }{{$}}
// CHECK-DAG: {{^}}macro twice!(x){{$}}
// CHECK-DAG: var read: bool = true{{$}}
// CHECK-DAG: var mode: u16 = 0o666{{$}}
// CHECK-DAG: var size: usize{{$}}
// CHECK-DAG: {{^}}var counter: i32{{$}}
