// The branch kept by an `eval if` on a type fact, decided once types are
// resolved: its out-of-line definitions are judged then, against the
// declarations and against each other, and the discarded branch's are not.
// An `inline` member no kept branch defines has no body.

class Box {
    pub fn get(self) -> i32
    pub fn twice(self) -> i32
    pub inline fn quick(self) -> i32
}

eval if sizeof u64 == 4 {
    fn Box::gone(self) -> i32 { return 1 }
    fn Box::get(self, n: string) -> i32 { return 1 }
    fn Box::twice(self) -> i32 { return 1 }
    inline fn Box::quick(self) -> i32 { return 1 }
} else {
    fn Box::absent(self) -> i32 { return 1 }
    fn Box::get(self, n: i32) -> i32 { return 1 }
    fn Box::twice(self) -> i32 { return 1 }
    fn Box::twice(self) -> i32 { return 2 }
}

fn main() -> i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: eval_if_out_of_line_late_errors.k:9:9: error [R062E]: 'quick' is declared inline but has no body
// CHECK: eval_if_out_of_line_late_errors.k:18:5: error [R031E]: out-of-line definition of 'absent' does not match any declaration in 'Box'
// CHECK: eval_if_out_of_line_late_errors.k:19:5: error [R031E]: out-of-line definition of 'get' does not match any declaration in 'Box'
// CHECK: eval_if_out_of_line_late_errors.k:21:5: error [R029E]: redefinition of 'twice'
// CHECK: eval_if_out_of_line_late_errors.k:20:5: note [R029N]: previous definition of 'twice' is here
