// A call that returns its own generic parameter takes a literal at the
// candidates of the literal's own kind (`id(1)` an integer, `id(1.5)` a
// float): the one candidate of that kind is called, whichever type it takes,
// and a type argument or a cast chooses between several. Each is written
// inferred and with its type argument.

fn <T> id(x: T) -> T = x
fn <T> second(a: T, b: T) -> T = b

fn ka(x: i32) -> i32 = 1
fn ka(x: f64) -> i32 = 2

fn kb(x: i32) -> i32 = 1
fn kb(x: i64) -> i32 = 2

fn kc(x: i64) -> i32 = 1
fn kc(x: f64) -> i32 = 2

fn kd(x: i32) -> i32 = 1
fn kd(x: char) -> i32 = 2

fn ke(x: i8) -> i32 = 1
fn ke(x: f64) -> i32 = 2

fn kf(x: f32) -> i32 = 1
fn kf(x: f64) -> i32 = 2

fn main() -> i32 {
    if ka(id(1)) != 1 || ka(id<i32>(1)) != 1 {
        return 1
    }

    if ka(id(1.0)) != 2 || ka(id<f64>(1.0)) != 2 || ka(id<f64>(1)) != 2 {
        return 2
    }

    if kc(id(1)) != 1
        || kc(id<i64>(1)) != 1
        || kc(second(1, 2)) != 1
        || kc(second<i64>(1, 2)) != 1 {
        return 3
    }

    if kc(id<f64>(1)) != 2 || kc(id(1.5)) != 2 {
        return 4
    }

    if kd(id(1)) != 1 || kd(id<i32>(1)) != 1 || kd(id('c')) != 2 {
        return 5
    }

    if ke(id(1)) != 1 || ke(id<i8>(1)) != 1 || ke(second(1, 2)) != 1 {
        return 6
    }

    if ke(id<f64>(1)) != 2 || ke(id(1.5)) != 2 {
        return 7
    }

    if kb(id(1 as i64)) != 2 || kb(id(1) as i64) != 2 || kb(id<i64>(1)) != 2 {
        return 8
    }

    if kb(id<i32>(1)) != 1 || kb(id(1 as i32)) != 1 || kb(second<i64>(1, 2)) != 2 {
        return 9
    }

    if kf(id(1.5)) != 2 || kf(id<f64>(1.5)) != 2 || kf(id<f32>(1.5)) != 1 {
        return 10
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
