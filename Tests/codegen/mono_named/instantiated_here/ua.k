import gen
pub fn use_a() -> i32 {
    var n = gen::all(3)
    var d = gen::Duck<i32>(4)
    var s = gen::Sized<i32, sizeof string>()
    return n + gen::hot(5) + d.get() + s.get(6)
}
