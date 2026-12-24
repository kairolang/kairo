// An `unsafe` that no node of the checked tree stands for is listed all the
// same, as unchecked: a macro nothing expands, an f-string hole in a branch
// dropped as text, a type that is no pointer, and a binder that is thrown away

fn w(x: i32) -> i32 {
    return x
}

fn w(x: i32) unsafe -> i32 {
    return x + 1
}

macro never!(e) { unsafe w(e) }

eval if defined!(KAIRO_TEST_HERE) {
    fn pick() -> string {
        return "0"
    }
} else {
    fn pick() -> string {
        return f"{unsafe w(2)} {f"{unsafe (w(3))}"}"
    }
}

fn number(x: unsafe i32) -> i32 {
    return x
}

fn main() -> i32 {
    var s = pick()
    var (c, unsafe *_) = (1, 2)
    return number(c)
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s -D KAIRO_TEST_HERE --print-unsafe | %FileCheck %s --match-full-lines --implicit-check-not="{{.+}}"
// CHECK: {{.*[/]}}print_unsafe_unseen.k:9:14: fn: fn w(x: i32) unsafe -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_unseen.k:13:19: unchecked: macro never!(e) { unsafe w(e) }
// CHECK-NEXT: {{.*[/]}}print_unsafe_unseen.k:21:19: unchecked: return f"{unsafe w(2)} {f"{unsafe (w(3))}"}"
// CHECK-NEXT: {{.*[/]}}print_unsafe_unseen.k:21:36: unchecked: return f"{unsafe w(2)} {f"{unsafe (w(3))}"}"
// CHECK-NEXT: {{.*[/]}}print_unsafe_unseen.k:25:14: unchecked: fn number(x: unsafe i32) -> i32 {
// CHECK-NEXT: {{.*[/]}}print_unsafe_unseen.k:31:13: unchecked: var (c, unsafe *_) = (1, 2)
// CHECK-NEXT: 6 unsafe uses, 5 unchecked, 0 imports not read on this target
