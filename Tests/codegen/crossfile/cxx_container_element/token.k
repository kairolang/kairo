// The element type of main.k's vectors, in a file that sorts after shapes.k.

pub class Token {
    pub var id:   i32
    pub var name: string

    pub fn Token(self, id: i32) {
        self.id   = id
        self.name = "t"
    }
}
