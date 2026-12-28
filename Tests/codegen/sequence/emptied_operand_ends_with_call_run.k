// What a move leaves behind in an operand that was computed ahead of its call
// ends with that call: the emptied nullable of a '??' or an 'unwrap!', and the
// local an enum's payload or an argument is taken from. The handles are the
// lowest free numbers, so one that ends later would close the handle the rest of
// the expression has opened meanwhile.

import std::io::println

var open: [bool; 8] = [false; 8]

fn take() -> i32 {
    for i in 0..8 {
        if !open[i] {
            open[i] = true
            return i
        }
    }

    return -1
}

/// The move copies the number and leaves it in the source.
class Handle {
    pub var fd: i32

    fn Handle(self) {
        self.fd = take()
    }

    fn Handle(self, fd: i32) {
        self.fd = fd
    }

    @move fn Handle(self, other: Self) = default

    fn op finally(self) {
        if self.fd >= 0 {
            open[self.fd] = false
        }
    }
}

class Keep {
    pub var h: Handle

    fn Keep(self) {
        self.h = Handle(-1)
    }

    @no_inline fn put(self, h: Handle) -> i32 {
        self.h = h
        return 1
    }
}

enum Event {
    One { h: Handle, k: i32 },
    None,
}

@no_inline fn may(c: bool) panic -> i32 {
    if c {
        panic "left"
    }

    return 3
}

@no_inline fn work(h: Handle, k: i32) -> i32 {
    return k
}

@no_inline fn event(e: Event, k: i32) -> i32 {
    return k
}

@no_inline fn made() -> Handle? {
    return Handle()
}

fn payload(k: *Keep) panic -> i32 {
    return event(Event::One { h: Handle(), k: may(false) }, 1) + k->put(Handle())
}

fn coalesced(k: *Keep) panic -> i32 {
    return work(made() ?? Handle(), may(false)) + k->put(Handle())
}

fn unwrapped(k: *Keep) -> i32 {
    return work(unwrap!(made()), 1) + k->put(Handle())
}

fn out_of_order(k: *Keep) panic -> i32 {
    return work(k: may(false), h: Handle()) + k->put(Handle())
}

fn say(const tag: string, k: *Keep) {
    println(f"{tag}: open {open[k->h.fd as usize]}")
    for i in 0..8 {
        open[i] = false
    }
}

fn main() -> i32 {
    var a = Keep()
    var n = try payload(&a) catch => 0
    say("payload", &a)
    var b = Keep()
    n += try coalesced(&b) catch => 0
    say("coalesced", &b)
    var c = Keep()
    n += unwrapped(&c)
    say("unwrapped", &c)
    var d = Keep()
    n += try out_of_order(&d) catch => 0
    say("out of order", &d)
    println(f"{n}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      payload: open true
// CHECK-NEXT: coalesced: open true
// CHECK-NEXT: unwrapped: open true
// CHECK-NEXT: out of order: open true
// CHECK-NEXT: 12
