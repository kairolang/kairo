// A destructor cannot be `unsafe`: it runs wherever a value of its type is
// destroyed, where no call is written for the prefix to select it. Alone or
// beside a safe one, the `unsafe` one is the error, with a fix-it that
// removes the modifier.

class R {
    pub var v: i32 = 0
    fn op finally(self) unsafe { }
}

class P {
    pub var v: i32 = 0
    fn op finally(self) { }
    fn op finally(self) unsafe { }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not=SC487W
// DIAG:     unsafe_finally.k:8:25: error [SC001E]: a destructor cannot be 'unsafe': it runs wherever a value is destroyed, where no call is written that 'unsafe' could prefix
// DIAG-DAG: fix-it:"{{.*}}unsafe_finally.k":{8:25-8:{{[0-9]+}}}:""
// DIAG-DAG: unsafe_finally.k:6:7: note [SC001N]: every 'R' value runs it when it is destroyed
// DIAG:     unsafe_finally.k:14:25: error [SC001E]: a destructor cannot be 'unsafe'
// DIAG-DAG: fix-it:"{{.*}}unsafe_finally.k":{14:25-14:{{[0-9]+}}}:""
// DIAG-DAG: unsafe_finally.k:11:7: note [SC001N]: every 'P' value runs it when it is destroyed
