// A value of X returned inside `eval if typeof T == X` is X for that
// instance: the branch is T's to decide per instance, never a concrete value
// refused into a checked T (and never a poison with no diagnostic).

// RUN: rm -f %t.exe
// RUN: %kairo --error-format=basic --diag-show-ids %s -o %t.exe
// RUN: %t.exe

struct IntData { var v: i32 }
struct FloatData { var f: f64 }
class Table {
    var ints: [IntData]
    var floats: [FloatData]
    fn <T> pop(self) -> T {
        eval if typeof T == IntData {
            return self.ints[0]
        } else if typeof T == FloatData {
            return self.floats[0]
        } else {
            return T()
        }
    }
}
fn main() -> i32 {
    var t = Table()
    var d = IntData()
    d.v = 7
    t.ints.push(d)
    var x = t.pop<IntData>()
    return x.v - 7
}
