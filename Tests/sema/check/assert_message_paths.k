// An assertion's message runs only when the condition is false, and no path
// through it reaches the next statement. So nothing it assigns, tests or
// moves counts after the assertion, and inside it the condition is false

fn text(s: string) -> string { return s }

class Owner {
    var s: string
    @move fn Owner(self, other: Self) { self.s = other.s }
    fn Owner(self) { self.s = "a".copy() }
}

fn eat(o: Owner) -> string { return "b".copy() }

fn assigned(k: i32) -> i32 {
    var b: bool
    assert k < 3, ({ b = true
        "x".copy() })
    return if b => 1 else => 0
    // CHECK: assert_message_paths.k:[[@LINE-1]]:15: error [SC179E]: 'b' is used before it is initialized
}

fn tested(p: *i32?, k: i32) -> i32 {
    assert k < 2, ({ if p == &null { return 1 }
        "x".copy() })
    return *p
    // CHECK: assert_message_paths.k:[[@LINE-1]]:13: error [SC265E]:
}

fn left(p: *i32?, k: i32) -> i32 {
    assert k < 3, ({ return 7
        "x".copy() })
    return *p
    // CHECK: assert_message_paths.k:[[@LINE-1]]:13: error [SC265E]:
}

fn moved(k: i32) -> i32 {
    var o = Owner()
    assert k < 3, eat(o)
    return o.s.size() as i32
}

fn cleared(p: *i32?, k: i32) -> i32 {
    var q = p
    if q == &null { return 0 }
    assert k < 2, ({ q = &null
        "x".copy() })
    return *q
}

fn inside(p: *i32?) -> i32 {
    assert p == &null, f"{*p}"
    return 3
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
