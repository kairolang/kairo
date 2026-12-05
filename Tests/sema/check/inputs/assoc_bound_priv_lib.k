pub interface Show {
    fn show(const self) -> i32
}

// declares `impl Show` in its own file: its priv `show` meets the bound
pub class Kept impl Show {
    pub fn Kept(self) { }
    priv fn show(const self) -> i32 { return 7 }
}

// structural only: its priv `show` meets nothing outside this file
pub class Loose {
    pub fn Loose(self) { }
    priv fn show(const self) -> i32 { return 9 }
}
