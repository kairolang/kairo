// A move in a `try` body read by several catch arms is one error, not one per
// arm.

struct Full {
    fn op panic(const self) -> string { return "full" }
}

struct Empty {
    fn op panic(const self) -> string { return "empty" }
}

struct Task {
    var name: string
}

fn eat(t: Task) panic -> i32 {
    if t.name.size() == 0 { panic Empty{} }
    if t.name.size() == 1 { panic Full{} }
    return 1
}

fn run() -> i32 {
    var t = Task { name: "ab" }
    try {
        var n = eat(t)
    } catch e: Empty {
        return t.name.size() as i32
    } catch e: Full {
        return t.name.size() as i32
    }

    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: one_move_one_error_across_catch_arms.k:27:16: error [SC052E]: 't' is used after being moved
