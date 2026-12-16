// A parameter whose type is itself a generic instance deduces the instance's arguments:
// Box<T>, Box<Box<T>>, an alias of a generic, [Box<T>;], *Box<T>, fn(Box<T>) -> T, a
// generic enum, and closures given for fn(A) -> B. No generic argument is written at any
// call; sizeof T and the value returned show what was chosen.

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) { self.v = v }
}

type <T> B2 = Box<T>
type BI = Box<i64>

enum <T> Res {
    Ok { value: T },
    Err { code: i32 },
    Nil,
}

fn <T> unbox(const b: Box<T>) -> T = b.v
fn <T> box_size(const b: Box<T>) -> usize = sizeof T
fn <T> unbox2(const b: Box<Box<T>>) -> T = b.v.v
fn <T> box2_size(const b: Box<Box<T>>) -> usize = sizeof T
fn <T> unbox_alias(const b: B2<T>) -> T = b.v
fn <T> boxes_size(const bs: [Box<T>;]) -> usize = sizeof T
fn <T> read_box_ptr(p: *Box<T>) -> T = p->v
fn <T> run(f: fn(Box<T>) -> T, const b: Box<T>) -> T = f(b)
fn get_v(const b: Box<i64>) -> i64 = b.v
fn <T> unwrap_or(const r: Res<T>, d: T) -> T {
    match r {
        case .Ok(var value) { return value }
        default { return d }
    }
}
fn <T> res_size(const r: Res<T>) -> usize = sizeof T
fn <A, B> app(f: fn(A) -> B, x: A) -> B = f(x)
fn <T> twice(f: fn(T) -> T, x: T) -> T = f(f(x))

fn main() -> i32 {
    var b = Box<i64>(5)
    if unbox(b) != 5 || box_size(b) != 8 { return 1 }

    var bb = Box<Box<i64>>(Box<i64>(6))
    if unbox2(bb) != 6 || box2_size(bb) != 8 { return 2 }
    var inner = unbox(bb)
    if inner.v != 6 { return 3 }

    var bi = BI(7)
    var c = B2<i32>(8)
    if unbox_alias(bi) != 7 || unbox_alias(c) != 8 || unbox(bi) != 7 { return 4 }

    var arr: [Box<i16>; 1] = [Box<i16>(1)]
    if boxes_size(arr) != 2 { return 5 }

    var p = &b
    if read_box_ptr(p) != 5 { return 6 }
    if run(get_v, b) != 5 { return 7 }

    var ok = Res<i64>::Ok { value: 5 }
    var nil: Res<i64> = .Nil
    if unwrap_or(ok, 1) != 5 || unwrap_or(nil, 1) != 1 || res_size(ok) != 8 { return 8 }

    var k: i64 = 3
    var add_k = fn (x: i64) -> i64 = x + k
    if app(add_k, 4) != 7 || twice(add_k, 1) != 7 { return 9 }
    if app(fn (x: i32) -> i32 = x + 1, 1) != 2 { return 10 }
    if twice(fn (x: i32) -> i32 { return x * 3 }, 2) != 18 { return 11 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
