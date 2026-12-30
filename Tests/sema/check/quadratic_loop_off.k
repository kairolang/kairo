// Without -Wquadratic-loop a quadratic loop is not reported.

fn main() -> i32 {
    var xs: [i32] = [1, 2]
    var ys: [i32] = []
    var s: string = ""
    var n = 0
    for x in xs {
        if x in xs {
            n += 1
        }

        ys.insert(0, x)
        s = f"{s}x"

        for y in xs {
            n += y
        }
    }

    return n
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=OFF --allow-empty
// RUN: { %kairo %s --type-check-only -Wquadratic-loop -A OPT006W 2>&1 || true; } | %FileCheck %s --check-prefix=OFF --allow-empty
// OFF-NOT: OPT006
// OFF-NOT: error [
// RUN: { %kairo %s --type-check-only -Wquadratic-loop 2>&1 || true; } | %FileCheck %s --check-prefix=ON --implicit-check-not='error ['
// ON-COUNT-4: warning [OPT006W]
// ON-NOT: warning [OPT006W]
