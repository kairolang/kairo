// The module z.k imports: its line raises its level to `vector`, which on
// s390x changes the alignment of every lane vector.

@set_file_target("vector")

pub struct S {
    pub var v: __builtin_f32x4
}

pub fn take(p: *__builtin_f32x4) { }
