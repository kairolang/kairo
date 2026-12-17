// A generic argument of void is the unit class in every position: a record's
// field, a class, an enum payload, a parameter and a return, and a nullable's
// payload. Each form is written with its argument and inferred from a call.

struct <T> Wrap { var x: T; var y: u8 }
class <T> Box {
    pub var t: T
    pub var k: u8
    fn Box(self, t: T, k: u8) { self.t = t; self.k = k }
}
enum <T> Res { Ok { v: T }, Bad { n: i32 } }

fn <T> mk(x: T) -> T { return x }
fn <T> wrap(x: T) -> Wrap<T> { return Wrap<T> { x: x, y: 3 } }
fn <T> boxed(x: T) -> Box<T> { return Box<T>(x, 4) }
fn <T> maybe(x: T) -> T? { return x }

fn code(r: Res<void>) -> i32 {
    return match r {
        case .Ok(var v) => 1
        case .Bad(var n) => n
    }
}

fn make(on: bool) -> void? {
    if on {
        return ()
    }
    return null
}

fn take(x: void?) -> bool { return x != null }

fn main() -> i32 {
    var a = Wrap<void> { x: (), y: 2 }
    var b = wrap(())
    var c = wrap<void>(())
    if sizeof Wrap<void> != 1 || a.y != 2 || b.y != 3 || c.y != 3 { return 1 }

    var d = Box<void>((), 5)
    var e = boxed(())
    if d.k != 5 || e.k != 4 { return 2 }

    if code(Res<void>::Ok { v: () }) != 1 || code(Res<void>::Bad { n: 9 }) != 9 { return 3 }

    var u = mk(())
    var w = mk<void>(())
    u = w
    if maybe(()) == null || maybe<void>(()) == null { return 4 }

    if !take(make(true)) || take(make(false)) || !take(()) { return 5 }
    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
