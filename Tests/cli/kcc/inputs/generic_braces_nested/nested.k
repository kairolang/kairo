/// The start value of a field is an array of arrays: neither declaration has a
/// constructor, each has one, or the specialization has.
struct <T> Plain {
    pub var k: i32
    pub var g: [[f32; 2]; 2] = [[63.1; 2]; 2]
}

struct <T> Plain<*T> {
    pub var k: i64
    pub var g: [[f64; 2]; 2] = [[63.1; 2]; 2]
}

struct <T> Built {
    pub var k: i32
    pub var g: [[f32; 2]; 2] = [[1.0, 2.0], [3.0, 63.1]]

    pub fn Built(self) {
        self.k = 2
    }
}

struct <T> Built<*T> {
    pub var k: i64
    pub var g: [[f64; 2]; 2] = [[1.0, 2.0], [3.0, 63.1]]

    pub fn Built(self) {
        self.k = 2
    }
}

struct <T> Mixed {
    pub var k: i32
    pub var g: [[[f32; 1]; 2]; 2] = [[[63.1; 1]; 2]; 2]
}

struct <T> Mixed<*T> {
    pub var k: i64
    pub var g: [[[f64; 1]; 2]; 2] = [[[63.1; 1]; 2]; 2]

    pub fn Mixed(self) {
        self.k = 2
    }
}

fn last(const a: [[f64; 2]; 2]) -> f64 {
    return a[1][1]
}

fn <E> second(const a: [[E; 2]; 2]) -> E {
    return a[1][0]
}

fn view(a: [[f64; 2];]) -> f64 {
    return a[1][1]
}

pub fn <T> plain(t: T) -> Plain<T> {
    return Plain<T> { k: 1 }
}

pub fn <T> built(t: T) -> Built<T> {
    return Built<T> { k: 1 }
}

pub fn <T> mixed(t: T) -> Mixed<T> {
    return Mixed<T> { k: 1 }
}

/// The list is the argument of a call.
pub fn <T> passed(t: T) -> f64 {
    return last([[63.5; 2]; 2]) + second([[1.0, 2.0], [3.0, 4.0]]) + view(
        [[2.0; 2]; 2],
    )
}
