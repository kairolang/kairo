// In a pack class's own body the pack is not known: a concrete argument to a
// method that takes it is refused at the call, as one is for a single
// parameter. Outside, a construction with no list infers the elements.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

class <...E> Row {
    fn Row(self, ...xs: E) { }

    fn add(self, ...xs: E) -> i32 {
        return 1
    }

    fn again(self, ...xs: E) -> i32 {
        // the pack goes on whole
        return self.add(xs...)
    }

    fn fixed(self) -> i32 {
        // CHECK: class_pack_own_body_call.k:[[@LINE+1]]:25: error [SC028E]: cannot convert 'i32' to 'E'
        return self.add(4)
    }
}

class <A, ...E> Led {
    fn Led(self, a: A, ...xs: E) { }
}

// the elements a written list gives are known
fn <...E> led(...xs: E) -> i32 {
    var r = Row<i32, E...>(7, xs...)
    return 0
}

fn main() -> i32 {
    var x: i32 = 1
    var b = Row(x)
    var c = Row(x, 2.0)
    var d = Led(x, x)
    var e = Row<i32, f64>(x, 2.0)
    var f = Led<i32, i64>(x, x)
    return led(x) + e.again(x, 2.0) + c.again(x, 2.0)
}
