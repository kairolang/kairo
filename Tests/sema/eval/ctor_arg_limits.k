// --cmax-const-eval-steps and --cmax-const-eval-depth bound the constructors
// run for generic value arguments.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --check-prefix=FINE --allow-empty
// RUN: { %kairo --type-check-only --cmax-const-eval-steps=60 %s 2>&1 || true; } | %FileCheck %s --check-prefix=STEPS
// RUN: { %kairo --type-check-only --cmax-const-eval-depth=8 %s 2>&1 || true; } | %FileCheck %s --check-prefix=DEPTH
// FINE-NOT: {{error|warning}}

eval fn down(n: i32) -> i32 { return if n == 0 => 0 else => down(n - 1) + 1 }

struct Count {
    var n: i32
    eval fn Count(self, n: i32) { self.n = down(n) }
}

class <eval C: Count> At { fn At(self) { } }

fn main() -> i32 {
    var a: At<Count { n: 30 }> = At<Count(30)>()
    return 0
}

// STEPS: error [SC192E]: {{.*}}it takes more than 60 steps (--cmax-const-eval-steps)
// DEPTH: error [SC192E]: {{.*}}it calls more than 8 deep (--cmax-const-eval-depth)
