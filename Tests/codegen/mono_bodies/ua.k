import gen
eval KA: i32 = gen::ct(3)
pub fn use_a() -> i32 {
    return gen::hot(3) + KA + gen::ded(4)
}
