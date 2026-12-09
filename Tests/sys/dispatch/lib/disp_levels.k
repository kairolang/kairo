/// The copies of disp.k's variant, one per level it names.

pub fn variant() -> u32 {
    eval if defined!(__AVX512BW__) {
        return 4
    } else if defined!(__AVX2__) {
        return 3
    } else if defined!(__SSE4_2__) {
        return 2
    } else if defined!(__x86_64__) {
        return 1
    } else if defined!(__aarch64__) {
        return 10
    } else {
        return 0
    }
}

pub fn step(x: u64) -> u64 {
    return x + variant()
}
