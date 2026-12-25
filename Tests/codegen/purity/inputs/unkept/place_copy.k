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

@pure pub fn take(c: Item) -> i32 {
    return c.x
}

@no_inline
pub fn plain(p: *Item) -> i32 {
    return take(*p)
}

@pure
@no_inline
pub fn kept(x: i32) -> i32 {
    return x + 1
}
