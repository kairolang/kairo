// '&x' is the address of 'x' and runs nothing, also where the C++ class of 'x'
// declares an 'operator&', as a member or as a free function: in a written '&',
// in a generic function, in an operator of an extension, and in the library's
// own code for a list, a map, a sort and a nullable, and in the text of a tuple

ffi "c++" import "inputs/slot.hh"

import std::io::println

class Holder {
    pub var slot: Slot
    pub var seat: Seat

    pub fn Holder(self, v: i32) {
        self.slot = make_slot(v)
        self.seat = make_seat(v + 1)
    }
}

extend Slot {
    fn op ~(const self) -> i32 {
        return self.value()
    }
}

fn <T> inside(x: T) -> bool {
    var y  = x
    var *p = &y
    var *q = &y
    return p == q
}

fn <T> text(const x: T) -> string {
    return f"{x}"
}

fn runs(name: string, value: string) {
    println(f"{name}: {value}, '&' ran {take_slot_runs()} {take_seat_runs()}")
}

fn main() -> i32 {
    var a  = make_slot(1)
    var b  = make_seat(2)
    var *p = &a
    var *q = &b
    runs("written", f"{p->value()} {q->value()}")

    var h  = Holder(3)
    var *f = &h.slot
    var *g = &h.seat
    runs("field", f"{f->value()} {g->value()}")

    runs("extension", f"{~a}")
    runs("generic", f"{inside(a)} {inside(b)}")

    var by = fn () -> i32 { return a.value() + b.value() }
    runs("closure", f"{by()}")

    var array: [Slot; 3] = [make_slot(5), make_slot(6), make_slot(7)]
    var sum              = 0
    for *s in array {
        sum += s->value()
    }

    runs("array", f"{sum}")

    var seats: [Seat; 2] = [make_seat(8), make_seat(9)]
    sum = 0
    for *s in seats {
        sum += s->value()
    }

    runs("array of the free one", f"{sum}")

    var list: [Slot] = []
    for i in 0..40 {
        list.push(make_slot((i * 7) % 40))
    }

    list.sort_by(
        fn (x: *const Slot, y: *const Slot) -> Ordering { return x->value() <=> y->value() },
    )

    runs("sorted", f"{list[0].value()} {list[1].value()} {list[39].value()}")

    var line: [Seat] = []
    for i in 0..40 {
        line.push(make_seat((i * 7) % 40))
    }

    line.sort_by(
        fn (x: *const Seat, y: *const Seat) -> Ordering { return x->value() <=> y->value() },
    )

    runs(
        "sorted free one",
        f"{line[0].value()} {line[1].value()} {line[39].value()}",
    )

    var map: {i32: Slot} = {}
    var men: {i32: Seat} = {}
    for i in 0..20 {
        map[i] = make_slot(i + 100)
        men[i] = make_seat(i + 200)
    }

    map[3] = make_slot(30)
    runs(
        "map",
        f"{map[3].value()} {map[19].value()} {men[3].value()} {men[19].value()}",
    )

    var n: Slot? = make_slot(40)
    n = make_slot(41)
    var m: Seat? = make_seat(42)
    if n != null && m != null {
        runs("nullable", f"{n.value()} {m.value()}")
    }

    var both = (make_slot(50), make_seat(51), 52)
    runs("tuple", f"{both}")
    runs("generic tuple", text(both))
    runs("tuple printed", f"{both.0.value()} {both.1.value()}")

    var rows: [(Slot, Seat)] = [(make_slot(60), make_seat(61)), (make_slot(62), make_seat(63))]
    runs("list of tuples", f"{rows}")
    runs("generic list", text(rows))
    runs("list printed", f"{rows[0].0.value()} {rows[1].1.value()}")

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      written: 1 2, '&' ran 0 0
// CHECK-NEXT: field: 3 4, '&' ran 0 0
// CHECK-NEXT: extension: 1, '&' ran 0 0
// CHECK-NEXT: generic: true true, '&' ran 0 0
// CHECK-NEXT: closure: 3, '&' ran 0 0
// CHECK-NEXT: array: 18, '&' ran 0 0
// CHECK-NEXT: array of the free one: 17, '&' ran 0 0
// CHECK-NEXT: sorted: 0 1 39, '&' ran 0 0
// CHECK-NEXT: sorted free one: 0 1 39, '&' ran 0 0
// CHECK-NEXT: map: 30 119 203 219, '&' ran 0 0
// CHECK-NEXT: nullable: 41 42, '&' ran 0 0
// CHECK-NEXT: tuple: (Slot @ 0x{{[0-9a-f]+}}, Seat @ 0x{{[0-9a-f]+}}, 52), '&' ran 0 0
// CHECK-NEXT: generic tuple: (Slot @ 0x{{[0-9a-f]+}}, Seat @ 0x{{[0-9a-f]+}}, 52), '&' ran 0 0
// CHECK-NEXT: tuple printed: 50 51, '&' ran 0 0
// CHECK-NEXT: list of tuples: [(Slot @ 0x{{[0-9a-f]+}}, Seat @ 0x{{[0-9a-f]+}}), (Slot @ 0x{{[0-9a-f]+}}, Seat @ 0x{{[0-9a-f]+}})], '&' ran 0 0
// CHECK-NEXT: generic list: [(Slot @ 0x{{[0-9a-f]+}}, Seat @ 0x{{[0-9a-f]+}}), (Slot @ 0x{{[0-9a-f]+}}, Seat @ 0x{{[0-9a-f]+}})], '&' ran 0 0
// CHECK-NEXT: list printed: 60 63, '&' ran 0 0
