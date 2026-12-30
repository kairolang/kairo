pub var runs = 0

pub class Tile {
    pub var side: i32 = 3
}

pub fn shape(const p: Tile) -> i32 {
    runs += 1
    return 2
}
