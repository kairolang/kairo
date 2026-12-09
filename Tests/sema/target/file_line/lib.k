// The module main.k imports: its first item is the file-scope target line,
// so the file's level has `avx2` and `fma`, and so does every function it
// declares.

@set_file_target("avx2,fma")

eval if defined!(__AVX2__) {
    pub eval AVX2_HERE: i32 = 1
} else {
    pub eval AVX2_HERE: i32 = 0
}

pub fn kern(a: f64, b: f64, c: f64) -> f64 { return a * b + c }

// The file's level has `avx`: by value is fine here.
pub fn wide(a: __builtin_f32x8) -> __builtin_f32x8 { return a + a }

pub inline fn helper(x: i32) -> i32 { return x + AVX2_HERE }

pub class Acc {
    pub var n: i32 = 0

    pub fn Acc(self, v: i32) { self.n = v }

    pub fn op + (self, o: Acc) -> Acc { return Acc(self.n + o.n) }
}

pub struct Plain {
    pub var x: i32
}
