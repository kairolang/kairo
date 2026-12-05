class Plain {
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

class <eval N: usize> Arr {
    fn get(self) -> usize {
        return N
    }
}

class <eval C: Pc> W {
    eval static fn get() -> usize {
        return C.n
    }
}

eval fn twice(n: usize) -> usize {
    return n * 2
}

eval fn width(p: Pc) -> usize {
    return p.n
}

fn main() -> i32 {
    var a: Arr<Plain<i32>::sz()>
    var b: Arr<twice(Plain<i32>::sz())>
    var c: W<Pc<i32>(4)>
    var d: Arr<width(Pc<i32>(4))>
    var e: [i32; twice(Plain<i32>::sz())]
    var f: Arr<Plain::sz()>
    var g: W<Pc(4)>
    return 0
}

// A generic argument list on a record with no generic parameters is R032E
// in a generic value argument (lines 35 to 38), whether the path is the
// argument itself, an argument of an eval call in it, or an eval class's
// construction, and in an eval call's argument inside an array length
// (line 39). Lines 40 and 41 write no list and are fine.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not="error ["
// CHECK-DAG: plain_record_args_value_argument.k:35:16: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: plain_record_args_value_argument.k:36:22: error [R032E]: 'Plain' is not generic and takes no generic arguments
// CHECK-DAG: plain_record_args_value_argument.k:37:14: error [R032E]: 'Pc' is not generic and takes no generic arguments
// CHECK-DAG: plain_record_args_value_argument.k:38:22: error [R032E]: 'Pc' is not generic and takes no generic arguments
// CHECK-DAG: plain_record_args_value_argument.k:39:24: error [R032E]: 'Plain' is not generic and takes no generic arguments

// Exactly those five: a second report of any of them fails here.
// RUN: %FileCheck %s --input-file=%t.out --check-prefix=COUNT
// COUNT-COUNT-5: error [
// COUNT-NOT: error [
