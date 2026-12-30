pub fn small(const s: string) -> i32 {
    return (u8::from_string(s) ?? 7) as i32
}
