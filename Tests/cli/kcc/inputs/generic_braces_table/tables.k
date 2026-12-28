/// Both declarations are built from braces.
struct <T> A {
    pub var k: [f32; 4]
    pub var g: [[f32; 2]; 2]
    pub var n: [i32; 4]
    pub var c: [i32; 3]
}

struct <T> A<*T> {
    pub var k: [f64; 4]
    pub var g: [[f64; 2]; 2]
    pub var n: [i64; 4]
    pub var c: [i64; 3]
}

/// One of them has a constructor.
struct <T> C {
    pub var k: [f32; 4]
    pub var g: [[f32; 2]; 2]
    pub var n: [i32; 4]
    pub var c: [i32; 3]
}

struct <T> C<*T> {
    pub var k: [f64; 4]
    pub var g: [[f64; 2]; 2]
    pub var n: [i64; 4]
    pub var c: [i64; 3]

    pub fn C(self) {
        self.k = [0.0; 4]
        self.g = [[0.0; 2]; 2]
        self.n = [0; 4]
        self.c = [0; 3]
    }
}

var calls: i32 = 0

pub fn next() -> i32 {
    calls += 1
    return calls
}

pub fn <T> braces(t: T) -> A<T> {
    return A<T> { k: [0.1; 4], g: [[63.1; 2]; 2], n: [-200, 128, 7, 65536], c: [next(); 3] }
}

pub fn <T> named(t: T) -> C<T> {
    return C<T> { k: [0.1; 4], g: [[63.1; 2]; 2], n: [-200, 128, 7, 65536], c: [next(); 3] }
}
