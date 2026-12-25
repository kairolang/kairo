pub var level = 1

pub thread own: i32 = 3

pub var row: [i32; 4] = [1, 2, 3, 4]

pub fn raise() {
    level += 1
}

@no_inline
pub fn plain() -> i32 {
    static s: i32 = level
    return s
}
