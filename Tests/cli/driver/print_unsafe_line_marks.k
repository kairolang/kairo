// Two uses that @line reports at one place are two uses

fn main() -> i32 {
    var x = 1
    @line(40)
    var a = unsafe (x)
    @line(40)
    var b = unsafe (x)
    return a + b
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_line_marks.k:40:13: expr: var a = unsafe (x)
// CHECK-NEXT: {{.*[/]}}print_unsafe_line_marks.k:40:13: expr: var b = unsafe (x)
// CHECK-NEXT: 2 unsafe uses, 0 unchecked, 0 imports not read on this target
