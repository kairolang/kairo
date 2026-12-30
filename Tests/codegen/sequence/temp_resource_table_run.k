// A type that owns a numbered resource, held by two temporaries of one
// expression: each number is acquired once and released once, whether the
// expression ends or a panic leaves it between the two. `Res` is a slot of a
// table; the table counts what was done to each slot, so a second release or
// a missing one is seen even where the objects balance. Shapes: a borrowed
// argument, and every ordered operator, builtin on the values
// read from the temporaries and declared by the class.

import std::io::println

var taken: [i32; 8] = [0, 0, 0, 0, 0, 0, 0, 0]
var freed: [i32; 8] = [0, 0, 0, 0, 0, 0, 0, 0]
var held:  i32      = 0                        // the most held at once
var open:  i32      = 0

struct Refused { var slot: i32 }

class Res {
    var slot: i32
    fn Res(self, slot: i32) {
        self.slot = slot
        taken[slot] += 1
        open += 1
        if open > held {
            held = open
        }
    }

    @move fn Res(self, other: Self) {
        self.slot = other.slot
    }

    fn op finally(self) {
        freed[self.slot] += 1
        open -= 1
    }

    fn op + (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op - (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op * (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op / (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op % (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op & (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op | (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op ^ (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op << (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op >> (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op < (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op > (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op <= (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op >= (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op == (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }

    fn op != (const self, const o: Self) -> i32 {
        return self.slot * 8 + o.slot
    }
}

fn acq(slot: i32) -> Res {
    return Res(slot)
}

fn try_acq(slot: i32) panic(Refused) -> Res {
    if slot > 5 {
        panic Refused { slot: slot }
    }

    return Res(slot)
}

fn read(const r: Res) -> i32 {
    return r.slot
}

fn try_read(const r: Res) panic(Refused) -> i32 {
    if r.slot > 4 {
        panic Refused { slot: r.slot }
    }

    return r.slot
}

fn bothc(const a: Res, const b: Res) -> i32 {
    return a.slot * 8 + b.slot
}

/// Slot `a` and, when `b` is not 0, slot `b` were each acquired and released
/// once, nothing else was, and `most` were held at once.
fn ck(const name: string, a: i32, b: i32, most: i32) -> i32 {
    var bad = 0
    for var i = 0; i < 8; i += 1 {
        var want = if (i == a || b != 0 && i == b) => 1 else => 0
        if taken[i] != want || freed[i] != want {
            println(
                f"{name}: slot {i} acquired {taken[i]} released {freed[i]}, want {want}",
            )

            bad = 1
        }

        taken[i] = 0
        freed[i] = 0
    }

    if held != most {
        println(f"{name}: held {held} at once, want {most}")
        bad = 1
    }

    held = 0
    open = 0
    return bad
}

fn borrow_plain() -> i32 {
    return bothc(acq(1), acq(2))
}

fn borrow_exit() panic(Refused) -> i32 {
    return bothc(acq(1), try_acq(6))
}

fn plus_plain() {
    var x = read(acq(1)) + read(acq(2))
}

fn plus_exit() panic(Refused) {
    var x = read(acq(1)) + try_read(acq(5))
}

fn plus_op() {
    var x = acq(1) + acq(2)
}

fn plus_op_exit() panic(Refused) {
    var x = acq(1) + try_acq(6)
}

fn minus_plain() {
    var x = read(acq(1)) - read(acq(2))
}

fn minus_exit() panic(Refused) {
    var x = read(acq(1)) - try_read(acq(5))
}

fn minus_op() {
    var x = acq(1) - acq(2)
}

fn minus_op_exit() panic(Refused) {
    var x = acq(1) - try_acq(6)
}

fn star_plain() {
    var x = read(acq(1)) * read(acq(2))
}

fn star_exit() panic(Refused) {
    var x = read(acq(1)) * try_read(acq(5))
}

fn star_op() {
    var x = acq(1) * acq(2)
}

fn star_op_exit() panic(Refused) {
    var x = acq(1) * try_acq(6)
}

fn slash_plain() {
    var x = read(acq(1)) / read(acq(2))
}

fn slash_exit() panic(Refused) {
    var x = read(acq(1)) / try_read(acq(5))
}

fn slash_op() {
    var x = acq(1) / acq(2)
}

fn slash_op_exit() panic(Refused) {
    var x = acq(1) / try_acq(6)
}

fn percent_plain() {
    var x = read(acq(1)) % read(acq(2))
}

fn percent_exit() panic(Refused) {
    var x = read(acq(1)) % try_read(acq(5))
}

fn percent_op() {
    var x = acq(1) % acq(2)
}

fn percent_op_exit() panic(Refused) {
    var x = acq(1) % try_acq(6)
}

fn and_plain() {
    var x = read(acq(1)) & read(acq(2))
}

fn and_exit() panic(Refused) {
    var x = read(acq(1)) & try_read(acq(5))
}

fn and_op() {
    var x = acq(1) & acq(2)
}

fn and_op_exit() panic(Refused) {
    var x = acq(1) & try_acq(6)
}

fn or_plain() {
    var x = read(acq(1)) | read(acq(2))
}

fn or_exit() panic(Refused) {
    var x = read(acq(1)) | try_read(acq(5))
}

fn or_op() {
    var x = acq(1) | acq(2)
}

fn or_op_exit() panic(Refused) {
    var x = acq(1) | try_acq(6)
}

fn xor_plain() {
    var x = read(acq(1)) ^ read(acq(2))
}

fn xor_exit() panic(Refused) {
    var x = read(acq(1)) ^ try_read(acq(5))
}

fn xor_op() {
    var x = acq(1) ^ acq(2)
}

fn xor_op_exit() panic(Refused) {
    var x = acq(1) ^ try_acq(6)
}

fn shl_plain() {
    var x = read(acq(1)) << read(acq(2))
}

fn shl_exit() panic(Refused) {
    var x = read(acq(1)) << try_read(acq(5))
}

fn shl_op() {
    var x = acq(1) << acq(2)
}

fn shl_op_exit() panic(Refused) {
    var x = acq(1) << try_acq(6)
}

fn shr_plain() {
    var x = read(acq(1)) >> read(acq(2))
}

fn shr_exit() panic(Refused) {
    var x = read(acq(1)) >> try_read(acq(5))
}

fn shr_op() {
    var x = acq(1) >> acq(2)
}

fn shr_op_exit() panic(Refused) {
    var x = acq(1) >> try_acq(6)
}

fn lt_plain() {
    var x = read(acq(1)) < read(acq(2))
}

fn lt_exit() panic(Refused) {
    var x = read(acq(1)) < try_read(acq(5))
}

fn lt_op() {
    var x = acq(1) < acq(2)
}

fn lt_op_exit() panic(Refused) {
    var x = acq(1) < try_acq(6)
}

fn gt_plain() {
    var x = read(acq(1)) > read(acq(2))
}

fn gt_exit() panic(Refused) {
    var x = read(acq(1)) > try_read(acq(5))
}

fn gt_op() {
    var x = acq(1) > acq(2)
}

fn gt_op_exit() panic(Refused) {
    var x = acq(1) > try_acq(6)
}

fn le_plain() {
    var x = read(acq(1)) <= read(acq(2))
}

fn le_exit() panic(Refused) {
    var x = read(acq(1)) <= try_read(acq(5))
}

fn le_op() {
    var x = acq(1) <= acq(2)
}

fn le_op_exit() panic(Refused) {
    var x = acq(1) <= try_acq(6)
}

fn ge_plain() {
    var x = read(acq(1)) >= read(acq(2))
}

fn ge_exit() panic(Refused) {
    var x = read(acq(1)) >= try_read(acq(5))
}

fn ge_op() {
    var x = acq(1) >= acq(2)
}

fn ge_op_exit() panic(Refused) {
    var x = acq(1) >= try_acq(6)
}

fn eq_plain() {
    var x = read(acq(1)) == read(acq(2))
}

fn eq_exit() panic(Refused) {
    var x = read(acq(1)) == try_read(acq(5))
}

fn eq_op() {
    var x = acq(1) == acq(2)
}

fn eq_op_exit() panic(Refused) {
    var x = acq(1) == try_acq(6)
}

fn ne_plain() {
    var x = read(acq(1)) != read(acq(2))
}

fn ne_exit() panic(Refused) {
    var x = read(acq(1)) != try_read(acq(5))
}

fn ne_op() {
    var x = acq(1) != acq(2)
}

fn ne_op_exit() panic(Refused) {
    var x = acq(1) != try_acq(6)
}

fn main() -> i32 {
    var r = 0
    if borrow_plain() != 10 {
        r += 1
    }

    r += ck("borrow", 1, 2, 2)
    try {
        borrow_exit()
        r += 1
    } catch { }
    r += ck("borrow exit", 1, 0, 1)

    plus_plain()
    r += ck("+", 1, 2, 2)
    try {
        plus_exit()
        r += 1
    } catch { }
    r += ck("+ exit", 1, 5, 2)
    plus_op()
    r += ck("op +", 1, 2, 2)
    try {
        plus_op_exit()
        r += 1
    } catch { }
    r += ck("op + exit", 1, 0, 1)
    minus_plain()
    r += ck("-", 1, 2, 2)
    try {
        minus_exit()
        r += 1
    } catch { }
    r += ck("- exit", 1, 5, 2)
    minus_op()
    r += ck("op -", 1, 2, 2)
    try {
        minus_op_exit()
        r += 1
    } catch { }
    r += ck("op - exit", 1, 0, 1)
    star_plain()
    r += ck("*", 1, 2, 2)
    try {
        star_exit()
        r += 1
    } catch { }
    r += ck("* exit", 1, 5, 2)
    star_op()
    r += ck("op *", 1, 2, 2)
    try {
        star_op_exit()
        r += 1
    } catch { }
    r += ck("op * exit", 1, 0, 1)
    slash_plain()
    r += ck("/", 1, 2, 2)
    try {
        slash_exit()
        r += 1
    } catch { }
    r += ck("/ exit", 1, 5, 2)
    slash_op()
    r += ck("op /", 1, 2, 2)
    try {
        slash_op_exit()
        r += 1
    } catch { }
    r += ck("op / exit", 1, 0, 1)
    percent_plain()
    r += ck("%", 1, 2, 2)
    try {
        percent_exit()
        r += 1
    } catch { }
    r += ck("% exit", 1, 5, 2)
    percent_op()
    r += ck("op %", 1, 2, 2)
    try {
        percent_op_exit()
        r += 1
    } catch { }
    r += ck("op % exit", 1, 0, 1)
    and_plain()
    r += ck("&", 1, 2, 2)
    try {
        and_exit()
        r += 1
    } catch { }
    r += ck("& exit", 1, 5, 2)
    and_op()
    r += ck("op &", 1, 2, 2)
    try {
        and_op_exit()
        r += 1
    } catch { }
    r += ck("op & exit", 1, 0, 1)
    or_plain()
    r += ck("|", 1, 2, 2)
    try {
        or_exit()
        r += 1
    } catch { }
    r += ck("| exit", 1, 5, 2)
    or_op()
    r += ck("op |", 1, 2, 2)
    try {
        or_op_exit()
        r += 1
    } catch { }
    r += ck("op | exit", 1, 0, 1)
    xor_plain()
    r += ck("^", 1, 2, 2)
    try {
        xor_exit()
        r += 1
    } catch { }
    r += ck("^ exit", 1, 5, 2)
    xor_op()
    r += ck("op ^", 1, 2, 2)
    try {
        xor_op_exit()
        r += 1
    } catch { }
    r += ck("op ^ exit", 1, 0, 1)
    shl_plain()
    r += ck("<<", 1, 2, 2)
    try {
        shl_exit()
        r += 1
    } catch { }
    r += ck("<< exit", 1, 5, 2)
    shl_op()
    r += ck("op <<", 1, 2, 2)
    try {
        shl_op_exit()
        r += 1
    } catch { }
    r += ck("op << exit", 1, 0, 1)
    shr_plain()
    r += ck(">>", 1, 2, 2)
    try {
        shr_exit()
        r += 1
    } catch { }
    r += ck(">> exit", 1, 5, 2)
    shr_op()
    r += ck("op >>", 1, 2, 2)
    try {
        shr_op_exit()
        r += 1
    } catch { }
    r += ck("op >> exit", 1, 0, 1)
    lt_plain()
    r += ck("<", 1, 2, 2)
    try {
        lt_exit()
        r += 1
    } catch { }
    r += ck("< exit", 1, 5, 2)
    lt_op()
    r += ck("op <", 1, 2, 2)
    try {
        lt_op_exit()
        r += 1
    } catch { }
    r += ck("op < exit", 1, 0, 1)
    gt_plain()
    r += ck(">", 1, 2, 2)
    try {
        gt_exit()
        r += 1
    } catch { }
    r += ck("> exit", 1, 5, 2)
    gt_op()
    r += ck("op >", 1, 2, 2)
    try {
        gt_op_exit()
        r += 1
    } catch { }
    r += ck("op > exit", 1, 0, 1)
    le_plain()
    r += ck("<=", 1, 2, 2)
    try {
        le_exit()
        r += 1
    } catch { }
    r += ck("<= exit", 1, 5, 2)
    le_op()
    r += ck("op <=", 1, 2, 2)
    try {
        le_op_exit()
        r += 1
    } catch { }
    r += ck("op <= exit", 1, 0, 1)
    ge_plain()
    r += ck(">=", 1, 2, 2)
    try {
        ge_exit()
        r += 1
    } catch { }
    r += ck(">= exit", 1, 5, 2)
    ge_op()
    r += ck("op >=", 1, 2, 2)
    try {
        ge_op_exit()
        r += 1
    } catch { }
    r += ck("op >= exit", 1, 0, 1)
    eq_plain()
    r += ck("==", 1, 2, 2)
    try {
        eq_exit()
        r += 1
    } catch { }
    r += ck("== exit", 1, 5, 2)
    eq_op()
    r += ck("op ==", 1, 2, 2)
    try {
        eq_op_exit()
        r += 1
    } catch { }
    r += ck("op == exit", 1, 0, 1)
    ne_plain()
    r += ck("!=", 1, 2, 2)
    try {
        ne_exit()
        r += 1
    } catch { }
    r += ck("!= exit", 1, 5, 2)
    ne_op()
    r += ck("op !=", 1, 2, 2)
    try {
        ne_op_exit()
        r += 1
    } catch { }
    r += ck("op != exit", 1, 0, 1)
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
