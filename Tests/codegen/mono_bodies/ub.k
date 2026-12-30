import gen
eval KB: i32 = gen::ct(3)
pub fn use_b() -> i32 {
    return gen::hot(3) + KB + gen::ded(4)
}
