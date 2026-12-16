// Value parameters deduced from an argument: an array's length (N from [T; N]), an enum
// value and a struct value from the class instance (W<Mode::B>, W<Cfg(4)>), and a class's
// own length parameter (Ring<T, N>). None is written at a call.

enum Mode { A, B, C }
struct Cfg {
    pub var n: i32
    eval fn Cfg(self, n: i32) { self.n = n }
}
class <eval M: Mode> WM {
    fn id(const self) -> i32 { if M == Mode::B { return 2 } return 1 }
}
class <eval C: Cfg> WC {
    fn n(const self) -> i32 = C.n
}
class <T, eval N: usize> Ring {
    pub var items: [T; N]
    pub fn Ring(self) { }
    pub fn cap(const self) -> usize = N
}

fn <eval N: usize> twice_len(const a: [i32; N]) -> usize = N * 2
fn <T impl Add, eval N: usize> total(const a: [T; N]) -> T {
    var s = a[0]
    for i in 1..N { s = s + a[i] }
    return s
}
fn <eval M: Mode> mode_id(const w: WM<M>) -> i32 = w.id()
fn <eval M: Mode> is_b(const w: WM<M>) -> bool = M == Mode::B
fn <eval C: Cfg> cfg_n(const w: WC<C>) -> i32 = C.n
fn <T, eval N: usize> ring_cap(const r: Ring<T, N>) -> usize = N
fn <T, eval N: usize> ring_elem(const r: Ring<T, N>) -> usize = sizeof T

fn main() -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    if twice_len(a) != 6 || total(a) != 6 { return 1 }
    var b: [f64; 2] = [1.5, 2.5]
    if total(b) != 4.0 { return 2 }

    var wb = WM<Mode::B>()
    var wa = WM<Mode::A>()
    if mode_id(wb) != 2 || mode_id(wa) != 1 || !is_b(wb) || is_b(wa) { return 3 }

    var wc = WC<Cfg(4)>()
    if cfg_n(wc) != 4 { return 4 }

    var r = Ring<i64, 4>()
    if ring_cap(r) != 4 || ring_elem(r) != 8 { return 5 }
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
