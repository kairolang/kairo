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

@pure pub fn op + (a: Item, b: Item) -> i32 {
    return a.x + b.x
}

@no_inline
pub fn plain(const a: Item, const b: Item) -> i32 {
    return a + b
}

@pure
@no_inline
pub fn kept(x: i32) -> i32 {
    return x + 1
}
