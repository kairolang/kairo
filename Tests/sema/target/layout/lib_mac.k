// The module mac.k imports: its line raises its level to `avx`, which on
// x86-64 macOS changes the alignment of every 256-bit lane vector.

@set_file_target("avx")

pub struct S {
    pub var v: __builtin_f32x8
}

pub struct N {
    pub var v: __builtin_f32x4
}

pub fn take(p: *__builtin_f32x8) { }

pub fn take_narrow(p: *__builtin_f32x4) { }
