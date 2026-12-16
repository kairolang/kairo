// An out-of-line definition in the branch an `eval if` keeps is judged as one
// written outside it.

class Box {
    pub fn get(self) -> i32
    pub fn twice(self) -> i32
}

eval if defined!(NO_SUCH_MACRO) {
    fn Box::gone(self) -> i32 { return 1 }
} else {
    fn Box::absent(self) -> i32 { return 1 }
    fn Box::get(self, n: i32) -> i32 { return 1 }
    fn Box::twice(self) -> i32 { return 1 }
    fn Box::twice(self) -> i32 { return 2 }
}

fn main() -> i32 = 0

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: eval_if_out_of_line_errors.k:12:5: error [R031E]: out-of-line definition of 'absent' does not match any declaration in its scope
// CHECK: eval_if_out_of_line_errors.k:13:5: error [R031E]: out-of-line definition of 'get' does not match any declaration in 'Box'
// CHECK: eval_if_out_of_line_errors.k:15:5: error [R029E]: redefinition of 'twice'
// CHECK: eval_if_out_of_line_errors.k:14:5: note [R029N]: previous definition of 'twice' is here
