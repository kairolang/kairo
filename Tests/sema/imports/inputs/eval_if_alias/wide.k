// The alias the importing test names: declared in a module-level `eval if`.

eval if defined!(WIDE) {
    pub type Wide = f128
} else {
    pub type Wide = i64
}

pub fn half(x: Wide) -> Wide {
    return x / (2 as Wide)
}
