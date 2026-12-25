var made = 0

pub fn count() -> i32 {
    return made
}

pub class Item {
    pub var x: i32
    pub fn Item(self, x: i32) {
        self.x = x
    }

    @copy pub fn Item(self, const o: Self) {
        made += 1
        self.x = o.x
    }
}

@pure
@no_inline
pub fn written(p: Item, const b: Item) -> i32 {
    p = b
    return p.x
}

@no_inline
pub fn plain(p: Item, const b: Item) -> i32 {
    p = b
    return p.x
}

@pure
@no_inline
pub fn kept(x: i32) -> i32 {
    return x + 1
}
