pub struct E1 {
    pub var code: i32 = 1
    pub fn op panic(const self) -> string = "e1"
}

pub struct E2 {
    pub var code: i32 = 2
    pub fn op panic(const self) -> string = "e2"
}

pub class C {
    pub var v: i32 = 0
    pub fn C(self) = default
    pub fn op +(self, o: i32) panic -> C
    pub fn op -(self) panic -> i32
    pub fn op [](self, i: i32) panic -> i32
    pub fn op *=(self, o: i32) panic
    pub fn op r++(self) panic -> C
    pub fn op in(self, x: i32) panic -> bool
    pub fn op as(self) panic -> i64
}
