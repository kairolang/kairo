// Another file with the same line: calls into lib.k are ordinary.

@set_file_target("avx2,fma")

import self::lib

pub fn from_same() -> f64 {
    var v: __builtin_f32x8
    var w = lib::wide(v)
    var a = lib::Acc(1) + lib::Acc(2)
    return lib::kern(0.1, 10.0, -1.0)
}
