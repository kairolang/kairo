priv static digit_pairs: [u8; 2] = [1, 2]
// the builtin library has a private static of this name too
priv static NUMTEXT_DIGIT_PAIRS: [u8; 2] = [3, 4]
priv struct Pair { var v: i32 }

pub fn pa_get() -> i32 = digit_pairs[1] + NUMTEXT_DIGIT_PAIRS[0] + Pair { v: 10 }.v
