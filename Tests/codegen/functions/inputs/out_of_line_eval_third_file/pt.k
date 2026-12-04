// The class: its eval members are declared here and defined in pt_impl.k.

pub class Pt {
    pub var x: i32

    pub eval fn Pt(self, x: i32) {
        self.x = x
    }

    pub eval static fn sq(v: i32) -> i32
    pub eval fn scaled(const self) -> i32
    pub eval fn op + (const self, o: Pt) -> Pt
}
