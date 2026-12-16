// A parameter whose type is a generic class nested in a generic class deduces the parameters
// of both, or of the one the parameter leaves open: `O<T>::I<U>` and `O<i32>::I<U>` each
// keep the instance the nested class is named through.

class <T> O {
    pub class <U> I {
        pub var u: U
        pub var t: T
        pub fn I(self, u: U, t: T) { self.u = u  self.t = t }
    }
    pub class P { pub var t: T  pub fn P(self, t: T) { self.t = t } }
}

fn <T, U> both(i: O<T>::I<U>) -> usize = sizeof T * 10 + sizeof U
fn <U> inner(i: O<i32>::I<U>) -> usize = sizeof U
fn <T> outer(i: O<T>::I<i64>) -> usize = sizeof T
fn <T> plain(p: O<T>::P) -> usize = sizeof T
fn <T, U> field(i: O<T>::I<U>, x: U) -> U { var u: U = i.u  return u }

fn main() -> i32 {
    var i = O<i32>::I<i64>(1, 2)
    if both(i) != 48 || inner(i) != 8 || outer(i) != 4 || both<i32, i64>(i) != 48 { return 1 }
    if plain(O<i16>::P(1)) != 2 || field(i, 4) != 1 { return 2 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
