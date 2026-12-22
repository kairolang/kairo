// A case guard runs before its arm is chosen, so it cannot take the payload
// of a move-only binder: a by-value use of the binder there is a copy the
// type does not have. The arm of the same match still takes it.

pub class H {
    priv var _fd: i32

    pub fn H(self, fd: i32) {
        self._fd = fd
    }

    @move
    pub fn H(self, other: Self) {
        self._fd  = other._fd
        other._fd = -1
    }

    fn op finally(self) { }
}

enum R { Ok { value: H }, Err { code: i32 } }

fn take(h: H) -> i32 = 1

fn guarded(r: R) -> i32 {
    match r {
        case .Ok(var value) where take(value) == 9 {
            return 1
        } case .Ok(var value) {
            return take(value)
        } default {
            return 0
        }
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: match_guard_borrows_move_only.k:[[@LINE-12]]:{{[0-9]+}}: error [SC182E]
// CHECK-NOT: {{error|warning}}
