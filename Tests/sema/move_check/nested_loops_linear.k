// The move check walks a loop's body a second time only when the first walk
// left something a second iteration could see. Nested loops whose bodies move
// nothing but their own locals are walked once, not 2^depth times: at this
// depth a doubling walk takes minutes.
// RUN: timeout 30 %kairo --type-check-only %s

var dropped: i32 = 0

class Tok {
    pub var id: i32 = 0
    fn Tok(self, id: i32) {
        self.id = id
    }

    @move fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            dropped += self.id
        }
    }
}

fn eat(t: Tok) -> i32 {
    return t.id
}

fn main() -> i32 {
    var n: i32 = 0
    for var k0: i32 = 0; k0 < 1; ++k0 {
        for var k1: i32 = 0; k1 < 1; ++k1 {
            for var k2: i32 = 0; k2 < 1; ++k2 {
                for var k3: i32 = 0; k3 < 1; ++k3 {
                    for var k4: i32 = 0; k4 < 1; ++k4 {
                        for var k5: i32 = 0; k5 < 1; ++k5 {
                            for var k6: i32 = 0; k6 < 1; ++k6 {
                                for var k7: i32 = 0; k7 < 1; ++k7 {
                                    for var k8: i32 = 0; k8 < 1; ++k8 {
                                        for var k9: i32 = 0; k9 < 1; ++k9 {
                                            for var k10: i32 = 0; k10 < 1; ++k10 {
                                                for var k11: i32 = 0; k11 < 1; ++k11 {
                                                    for var k12: i32 = 0; k12 < 1; ++k12 {
                                                        for var k13: i32 = 0; k13 < 1; ++k13 {
                                                            for var k14: i32 = 0; k14 < 1; ++k14 {
                                                                for var k15: i32 = 0; k15 < 1; ++k15 {
                                                                    for var k16: i32 = 0; k16 < 1; ++k16 {
                                                                        for var k17: i32 = 0; k17 < 1; ++k17 {
                                                                            for var k18: i32 = 0; k18 < 1; ++k18 {
                                                                                for var k19: i32 = 0; k19 < 1; ++k19 {
                                                                                    for var k20: i32 = 0; k20 < 1; ++k20 {
                                                                                        for var k21: i32 = 0; k21 < 1; ++k21 {
                                                                                            for var k22: i32 = 0; k22 < 1; ++k22 {
                                                                                                for var k23: i32 = 0; k23 < 1; ++k23 {
                                                                                                    for var k24: i32 = 0; k24 < 1; ++k24 {
                                                                                                        for var k25: i32 = 0; k25 < 1; ++k25 {
                                                                                                            for var k26: i32 = 0; k26 < 1; ++k26 {
                                                                                                                for var k27: i32 = 0; k27 < 1; ++k27 {
                                                                                                                    var t = Tok(
                                                                                                                        1,
                                                                                                                    )

                                                                                                                    n += eat(
                                                                                                                        t,
                                                                                                                    )
                                                                                                                }
                                                                                                            }
                                                                                                        }
                                                                                                    }
                                                                                                }
                                                                                            }
                                                                                        }
                                                                                    }
                                                                                }
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    return n
}
