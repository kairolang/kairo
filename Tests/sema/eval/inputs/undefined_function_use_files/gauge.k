// sq and conv are defined in gauge_impl.k, which imports this file, so its
// Sema runs after this one's: probe's uses are not errors when gauge_impl.k
// is part of the program. missing and lost are defined nowhere.

pub class Gauge {
    pub var v: i32

    pub eval static fn sq(v: i32) -> i32
    pub fn <U> conv(const self, u: U) -> i32
    pub eval static fn missing(v: i32) -> i32
    pub fn <U> lost(const self, u: U) -> i32
}

pub fn probe(const g: Gauge) -> i32 {
    return Gauge::sq(2) + g.conv(1)
}
