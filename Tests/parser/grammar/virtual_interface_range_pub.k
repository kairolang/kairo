// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s
//
// With a visibility keyword in front, the range of a `virtual interface`
// still starts at its own modifier: `virtual`, column 5 here.

// CHECK: virtual_interface_range_pub.k:[[@LINE+1]]:5: error [S046E]: expected interface name
pub virtual interface {
}
