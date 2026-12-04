// A destructor written 'pub' or with no keyword is accepted; it is public
// either way, so another file may run it early with 'finally()'.

pub class Marked {
    pub fn Marked(self) { }
    pub fn op finally(self) { }
}

pub class Unmarked {
    pub fn Unmarked(self) { }
    fn op finally(self) { }
}
