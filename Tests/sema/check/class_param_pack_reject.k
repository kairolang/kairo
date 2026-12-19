// `...xs: T` with T a parameter of the class is a run of arguments of the
// receiver's one element type: an element of another type is no match, for a
// method and for a member inherited from a generic base.

class <T> Box {
    fn put(self, ...xs: T) -> usize {
        return xs.size()
    }
}

class Sub derives Box<i64> { }

fn main() -> i32 {
    var b = Box<i32>{}
    var s = Sub{}
    b.put(1, "two")
    s.put(1, "two")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: class_param_pack_reject.k:16:5: error [SC063E]: no matching overload for call to 'put'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'string' to parameter 'xs'
// CHECK: class_param_pack_reject.k:17:5: error [SC063E]: no matching overload for call to 'put'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'string' to parameter 'xs'
