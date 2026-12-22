// A path a folded `eval if` ends is ended only on this target, so the code
// after it is not dead. Every token of a macro expansion has the
// invocation's range: the folded statements are told from the ones after them
// by node. A plain `return` inside an expansion still ends its path.

macro folded!() {
    fn pick(x: i32) -> i32 {
        eval if 1 == 1 {
            return x
        }

        return x + 1
    }

    fn nested(x: i32) -> i32 {
        eval if 1 == 1 {
            eval if 1 == 1 {
                return x
            }

            var y = x + 1
        }

        return x + 2
    }
}

macro dead!() {
    fn plain(x: i32) -> i32 {
        return x
        return x + 3
    }
}

folded!()
dead!()

fn main() -> i32 {
    return pick(0) + nested(0) + plain(0)
}

// --- lit wiring ---
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --implicit-check-not=SC003W
// CHECK: unreachable_folded_in_macro.k:[[@LINE-8]]:1: warning [SC003W]: unreachable code
