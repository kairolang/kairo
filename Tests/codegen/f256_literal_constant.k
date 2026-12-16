// An f256 / f512 literal is a constant: its digits are rounded once, to the
// encoding, while the program is compiled, and the value is built from that
// encoding. The optimized IR holds each encoding and calls no literal parser.
// One case per way a literal takes such a type: a float suffix, the variable
// it initializes, an integer with a float suffix, and an unsuffixed literal
// too large for f128, whose own type is then f256 or f512.

pub fn third() -> f256 {
    return 0.333333333333333333333333333333333333333333333333333333333333333333333333f256
}

pub fn tiny() -> f512 {
    var x: f512 = 2.5e-300
    return x
}

pub fn seven() -> f256 {
    return 7f256
}

pub fn huge() -> f256 {
    var h = 1e5000
    return h
}

pub fn vast() -> f512 {
    var v = 1e100000
    return v
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// The encodings are the library parser's for the same digits (F256::lit_,
// F512::lit_), printed in decimal as the IR prints an integer constant.
// RUN: %kairo %s -O2 --emit llvm-ir --emit-scope inputs -o %t.ll
// RUN: %FileCheck --input-file %t.ll %s
// RUN: %FileCheck --check-prefix=NOCALL --input-file %t.ll %s
// CHECK-LABEL: define {{.*}}third
// CHECK: 28947727834818252458504482369255186476898191585760661740038042400944733640021
// CHECK-LABEL: define {{.*}}tiny
// CHECK: 3351155751184202596605488953041008614372319306555698520952399012555949169642236789442978539841224703737110149213123406472287321976849063991104015210185729
// CHECK-LABEL: define {{.*}}seven
// CHECK: 28948215558226758991678794425336120720030164797461361780687940552656548790272
// CHECK-LABEL: define {{.*}}huge
// CHECK: 30782071274308390480167130750953576824072438255285934901537234210486607156362
// CHECK-LABEL: define {{.*}}vast
// CHECK: 3617428877736986205467276504934845373207970432189900985660678103539514570163827564917541835263277830686632400381632756616895381285761923683725581535714732
// NOCALL-NOT: lit_
// NOCALL-NOT: sf_parse
