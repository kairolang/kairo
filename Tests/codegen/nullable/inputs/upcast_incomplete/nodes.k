pub class Base {
    pub var k: i32 = 0

    pub fn Base(self) { }
}

/// First in Leaf, so a Leaf's Base is not at its own address.
pub class Tag {
    pub var t: i64 = 5

    pub fn Tag(self) { }
}

pub class Leaf derives Tag, Base {
    pub fn Leaf(self) {
        self.k = 7
    }
}
