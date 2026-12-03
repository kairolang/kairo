// MIN and MAX of the 256- and 512-bit integers (primitives.mdx, Limits),
// and integer literals wider than 128 bits: each is the exact value at its
// type, a float type included. Every limit is checked against the same
// value built with shifts, and printed in decimal against Python's exact
// integers.

import std::io

fn main() -> i32 {
    var one: u512    = 1
    var umax5: u512  = ~(0 as u512)
    var imin5: i512  = ((one << 511u512) as i512)
    var imax5: i512  = (((one << 511u512) - one) as i512)
    var umax2: u256  = ~(0 as u256)
    var imin2: i256  = (((1 as u256) << 255u256) as i256)
    var imax2: i256  = ((((1 as u256) << 255u256) - (1 as u256)) as i256)

    if u256::MAX != umax2 { return 1 }
    if u256::MIN != (0 as u256) { return 2 }
    if i256::MAX != imax2 { return 3 }
    if i256::MIN != imin2 { return 4 }
    if u512::MAX != umax5 { return 5 }
    if i512::MAX != imax5 { return 6 }
    if i512::MIN != imin5 { return 7 }

    // the limit at the head of a longer expression
    if (u256::MAX + (1 as u256)) != (0 as u256) { return 8 }
    if (i512::MIN + imax5) != (-1 as i512) { return 9 }

    // literals wider than 128 bits, unsigned and signed, negated at the minimum
    var p: u256 = 1606938044258990275541962092341162602522202993782792835301376
    if p != ((1 as u256) << 200u256) { return 10 }

    var m: i256 = -57896044618658097711785492504343953926634992332820282019728792003956564819968
    if m != i256::MIN { return 11 }

    var big: u512 = 13407807929942597099574024998205846127479365820592393377723561443721764030073546976801874298166903427690031858186486050853753882811946569946433649006084095u512
    if big != u512::MAX { return 12 }

    // a literal wider than 128 bits at a float type, positive and negated;
    // 2^300 needs 5 limbs
    var f: f64 = 1606938044258990275541962092341162602522202993782792835301376
    if f != 1.606938044258990275541962092341162602522202993782792835301376e60 { return 13 }

    var g: f64 = -1606938044258990275541962092341162602522202993782792835301376
    if g != -f { return 14 }

    var h: f256 = 2037035976334486086268445688409378161051468393665936250636140449354381299763336706183397376
    if h != 2037035976334486086268445688409378161051468393665936250636140449354381299763336706183397376.0f256 { return 15 }

    io::println(f"{u256::MAX}")
    io::println(f"{i256::MIN}")
    io::println(f"{i512::MIN}")
    io::println(f"{i512::MAX}")
    io::println(f"{p}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 115792089237316195423570985008687907853269984665640564039457584007913129639935
// CHECK-NEXT: -57896044618658097711785492504343953926634992332820282019728792003956564819968
// CHECK-NEXT: -6703903964971298549787012499102923063739682910296196688861780721860882015036773488400937149083451713845015929093243025426876941405973284973216824503042048
// CHECK-NEXT: 6703903964971298549787012499102923063739682910296196688861780721860882015036773488400937149083451713845015929093243025426876941405973284973216824503042047
// CHECK-NEXT: 1606938044258990275541962092341162602522202993782792835301376
