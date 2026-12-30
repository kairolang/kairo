// An f-string with a mistake in the branch of an `eval if` that compares types
// is reported as an error of the program, at the f-string. The check alone
// reports it too, and one function with no call is enough

import std::io::println

type List = [i32]

fn <T> whole(const v: T) -> string {
    eval if T == i32 {
        return "int"
    } else {
        // CHECK: :[[@LINE+1]]:17: error [SC001E]: this expression does not type-check
        return f"{unwrap!(v)}"
    }
}

fn <T> list(const v: T) -> string {
    eval if T == [i32] {
        // CHECK: :[[@LINE+1]]:17: error [SC001E]: this expression does not type-check
        return f"first {v[0]}"
    } else {
        return f"other {v}"
    }
}

fn <T> nullable(const v: T) -> string {
    eval if T == i64? {
        // CHECK: :[[@LINE+1]]:17: error [SC001E]: this expression does not type-check
        return f"{unwrap!(v)}"
    } else {
        return "other"
    }
}

fn <T> alias(const v: T) -> string {
    eval if typeof v == List {
        // CHECK: :[[@LINE+1]]:17: error [SC001E]: this expression does not type-check
        return f"{v[0]}"
    } else eval if typeof v == bool {
        return f"{v}"
    } else {
        // One error for an f-string inside another
        // CHECK: :[[@LINE+1]]:17: error [SC001E]: this expression does not type-check
        return f"<{f"{unwrap!(v)}"}> {"end"}"
    }
}

fn <T> not_called(const v: T) {
    eval if T == i32 {
        // CHECK: :[[@LINE+1]]:18: error [SC001E]: this expression does not type-check
        println(f"{unwrap!(v)}")
    }
}

interface Named {
    fn name(const self) -> i32
}

fn <T> in_closure(const v: T) -> string {
    eval if T == i32 {
        // CHECK: :[[@LINE+1]]:43: error [SC001E]: this expression does not type-check
        var f = fn () -> string { return f"{unwrap!(v)}" }
        return f()
    } else {
        return "other"
    }
}

fn <T> compared_inside(const v: T) -> string {
    eval if T impl Named {
        return "named"
    } else {
        eval if T == i32 {
            // CHECK: :[[@LINE+1]]:21: error [SC001E]: this expression does not type-check
            return f"{unwrap!(v)}"
        } else {
            return "other"
        }
    }
}

// The note is at the comparison, not at the `eval if` nearest to the f-string
fn <T> compared_outside(const v: T) -> string {
    // CHECK-DAG: :[[@LINE+1]]:13: note [SC001N]
    eval if T == i32 {
        eval if T impl Named {
            // CHECK-DAG: :[[@LINE+1]]:21: error [SC001E]: this expression does not type-check
            return f"{unwrap!(v)}"
        }

        return "int"
    } else {
        return "other"
    }
}

fn main() -> i32 {
    println(whole(1))
    println(list(true))
    println(nullable(true))
    println(alias(true))
    println(in_closure(1))
    println(compared_inside(1))
    println(compared_outside(1))
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: { %kairo %s -o %t.d/a.exe 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="nternal"
// RUN: not %kairo %s -o %t.d/a.exe
// RUN: test ! -e %t.d/a.exe
// RUN: { %kairo %s -c -o %t.d/a.o 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="nternal"
// RUN: test ! -e %t.d/a.o
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="nternal"
// RUN: not %kairo %s --type-check-only
