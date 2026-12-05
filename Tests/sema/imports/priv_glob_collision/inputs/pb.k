priv static digit_pairs: [u8; 2] = [5, 6]
priv struct Pair { var v: i32 }

pub fn pb_get() -> i32 = digit_pairs[1] + Pair { v: 100 }.v
