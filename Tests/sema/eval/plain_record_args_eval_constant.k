class Plain {
    eval K: usize = 4

    eval static fn sz() -> usize {
        return 4
    }
}

class Pc {
    pub var n: usize
    eval fn Pc(self, n: usize) {
        self.n = n
    }
}

eval fn twice(n: usize) -> usize {
    return n * 2
}

eval fn width(p: Pc) -> usize {
    return p.n
}

eval G: usize = Plain<i32>::sz()
eval H: usize = Plain<i32>::K
eval J: usize = twice(Plain<i32>::sz())
eval P: usize = width(Pc<i32>(4))

fn main() -> i32 {
    eval L: usize = Plain<i32>::sz()
    eval M: usize = twice(Plain<i32>::K)
    var  c        = Plain<i32>::sz()
    var  d        = Plain::sz() + Plain::K + width(Pc(4))
    return 0
}

// A generic argument list on a record with no generic parameters is R032E
// in an eval constant's value, at file scope (lines 24 to 27) and in a
// body (lines 30 and 31), whether the path is the value itself or an
// argument of an eval call, and for an eval class's construction
// (`Pc<i32>(4)`, line 27). The ordinary statement on line 32 reports the
// same error. Line 33 writes no list and is fine.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: plain_record_args_eval_constant.k:24:17: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: plain_record_args_eval_constant.k:25:17: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: plain_record_args_eval_constant.k:26:23: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: plain_record_args_eval_constant.k:27:23: error [R032E]: 'Pc' is not generic and takes no generic arguments
// CHECK-DAG: plain_record_args_eval_constant.k:30:21: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: plain_record_args_eval_constant.k:31:27: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: plain_record_args_eval_constant.k:32:21: error [R032E]: 'Plain' is not generic and takes no generic arguments

// Exactly those seven: a second report of any of them fails here.
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=COUNT
// COUNT-COUNT-7: error [
// COUNT-NOT: error [
