pub enum Color { Red, Green, Blue }
@open pub enum Sig { Hup, Int }
pub enum Mid { A = 1, B = 4000 }

pub struct Pair {
    var c: Color
    var b: u8
}

pub fn size_of_color() -> usize = sizeof(Color)
pub fn size_of_sig() -> usize = sizeof(Sig)
pub fn size_of_mid() -> usize = sizeof(Mid)
pub fn size_of_pair() -> usize = sizeof(Pair)
pub fn next(c: Color) -> Color = ((c as u8 + 1) % 3) as Color
