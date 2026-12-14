pub enum Color { Red, Green, Blue }

@export("kabi_shade")
pub fn shade(c: Color) -> u32 = (c as u32) * 10

pub ffi "c" fn kabi_pick(c: Color) -> Color {
    return if (c == Color::Red) => Color::Blue else => Color::Red
}
