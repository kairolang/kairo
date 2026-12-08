// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
//
// A free function that lives in another module and is not imported is a
// plain unresolved name inside an `extend` body (R020E), exactly as in a free
// function. The explicit-qualifier error (R049E) is reserved for a name that
// is a member of the enclosing type.

module other {
    pub eval fn far_away() -> i32 { return 3 }
}

class C {
    var a: i32 = 0
    fn near(self) -> i32 { return 1 }
}

extend C {
    fn missing(self) -> i32 {
        return far_away()
        // CHECK: missing_import_in_extend_body.k:[[#@LINE-1]]:16: error [R020E]: use of undeclared identifier 'far_away'
    }

    fn member(self) -> i32 {
        return near()
        // CHECK: missing_import_in_extend_body.k:[[#@LINE-1]]:16: error [R049E]
    }
}

fn main() -> i32 { return 0 }
