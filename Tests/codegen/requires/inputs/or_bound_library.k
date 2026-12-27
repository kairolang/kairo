// A library whose clauses name an interface that no importer names

pub interface Added { fn sum(const self) -> i32 }
pub interface Never { fn never(const self) -> i32 }
pub interface Walk { fn kids(const self) -> i32 }

pub class Yes {
    pub fn Yes(self) { }
    pub fn kids(const self) -> i32 { return 1 }
}

pub class No {
    pub fn No(self) { }
}

pub class <T> Kids {
    pub fn Kids(self) { }
}

extend <T> Kids<T> impl Added requires T impl Walk || T impl Never {
    pub fn sum(const self) -> i32 { return 5 }
}

pub fn <T> padd(const s: T) -> i32 requires T impl Added { return s.sum() }
pub fn <T> padd(const s: T) -> i32 requires !(T impl Added) { return 0 }
