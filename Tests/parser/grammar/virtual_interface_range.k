// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
//
// A declaration's range starts at its first modifier, as a class's does:
// a `virtual interface` with no name is reported at the `virtual`, column 1,
// not at the `interface` after it.

// CHECK: virtual_interface_range.k:[[@LINE+1]]:1: error [S046E]: expected interface name
virtual interface {
}
