pub fn large(const s: string) -> i32 {
    return (u64::from_string(s) ?? 9) as i32
}
