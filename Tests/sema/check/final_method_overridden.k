// `final` on a method locks its slot for every class below: an override of it
// is an error at the override, with a note at the `final` method. The keyword
// is not what makes the override (a method that matches a base's virtual one
// overrides it without), so each spelling is refused, and a C++ base's
// `final` counts as a Kairo one's does. A `final` method that has no slot
// has none to lock, and a method with other parameters overrides nothing.

ffi "c++" import "final_method_overridden.h";

class Base {
    virtual fn lead(self) -> i32 { return 1 }
    virtual fn trail(self) -> i32 { return 1 }
    virtual fn implicit(self) -> i32 { return 1 }
    virtual fn op +(self, o: i32) -> i32 { return 1 }
    virtual fn open(self) -> i32 { return 1 }
    final virtual fn at_once(self) -> i32 { return 1 }
    final fn plain(self) -> i32 { return 1 }
}

class Mid derives Base {
    final override fn lead(self) -> i32 { return 2 }
    override fn trail(self) final -> i32 { return 2 }
    final fn implicit(self) -> i32 { return 2 }
    final override fn op +(self, o: i32) -> i32 { return 2 }
    override fn open(self) -> i32 { return 2 }
}

class Leaf derives Mid {
    override fn lead(self) -> i32 { return 3 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'Leaf::lead' cannot override 'Mid::lead', which is 'final'
    // CHECK: final_method_overridden.k:21:5: note [I900N]: declared 'final' here; no class that derives 'Mid' can override it
    fn trail(self) -> i32 { return 3 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'Leaf::trail' cannot override 'Mid::trail', which is 'final'
    virtual fn implicit(self) -> i32 { return 3 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'Leaf::implicit' cannot override 'Mid::implicit', which is 'final'
    override fn op +(self, o: i32) -> i32 { return 3 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'Leaf::op +' cannot override 'Mid::op +', which is 'final'
    override fn at_once(self) -> i32 { return 3 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'Leaf::at_once' cannot override 'Base::at_once', which is 'final'

    override fn open(self) -> i32 { return 3 }
    fn plain(self) -> i32 { return 3 }
    fn lead(self, by: i32) -> i32 { return by }
}

class FromCxx derives CxxMid {
    override fn open(self) -> i32 { return 5 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'FromCxx::open' cannot override 'CxxMid::open', which is 'final'
    // CHECK: final_method_overridden.h:8:{{[0-9]+}}: note [I900N]: declared 'final' here; no class that derives 'CxxMid' can override it
    fn shut(self) -> i32 { return 5 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'FromCxx::shut' cannot override 'CxxBase::shut', which is 'final'
}

class OpenCxx derives CxxBase {
    override fn open(self) -> i32 { return 5 }
}

// A `final` with no slot in the first base does not answer for the second.
class Loose {
    final fn run(self) -> i32 { return 1 }
    final fn stop(self) -> i32 { return 1 }
}

class Run {
    virtual fn run(self) -> i32 { return 2 }
    virtual fn stop(self) -> i32 { return 2 }
}

class Fixed derives Run {
    final override fn run(self) -> i32 { return 3 }
}

class Both derives Loose, Fixed {
    override fn run(self) -> i32 { return 4 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'Both::run' cannot override 'Fixed::run', which is 'final'
    override fn stop(self) -> i32 { return 4 }
}

// Two instances of one generic base are two bases, each with its own method.
class <T> Sink {
    final virtual fn put(self, x: T) -> i32 { return 1 }
    virtual fn take(self, x: T) -> i32 { return 1 }
}

class Sinks derives Sink<i32>, Sink<string> {
    fn put(self, x: string) -> i32 { return 2 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'Sinks::put' cannot override 'Sink::put', which is 'final'
    override fn take(self, x: string) -> i32 { return 2 }
}

// The body that serves the instance says what is `final`: a specialization's
// own methods, never the primary's.
class <T> Slot {
    final virtual fn put(self, x: T) -> i32 { return 1 }
    virtual fn take(self, x: T) -> i32 { return 1 }
}

class <> Slot<string> {
    virtual fn put(self, x: string) -> i32 { return 2 }
    final virtual fn take(self, x: string) -> i32 { return 2 }
}

class <P> Slot<*P> {
    virtual fn put(self, x: *P) -> i32 { return 3 }
    final virtual fn take(self, x: *P) -> i32 { return 3 }
}

class OfPrimary derives Slot<i32> {
    override fn put(self, x: i32) -> i32 { return 4 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'OfPrimary::put' cannot override 'Slot::put', which is 'final'
    override fn take(self, x: i32) -> i32 { return 4 }
}

class OfFull derives Slot<i32>, Slot<string> {
    fn put(self, x: string) -> i32 { return 5 }
    fn take(self, x: string) -> i32 { return 5 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'OfFull::take' cannot override 'Slot::take', which is 'final'
}

class OfPartial derives Slot<*i32> {
    override fn put(self, x: *i32) -> i32 { return 6 }
    override fn take(self, x: *i32) -> i32 { return 6 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'OfPartial::take' cannot override 'Slot::take', which is 'final'
}

// A generic class is judged when no specialization can serve its base.
class <T> Any derives Slot<T> {
    override fn put(self, x: T) -> i32 { return 7 }
}

class <T> Same derives Sink<T> {
    override fn put(self, x: T) -> i32 { return 7 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'Same::put' cannot override 'Sink::put', which is 'final'
}

class CxxOfPrimary derives CxxSlot<i32> {
    override fn put(self, x: i32) -> i32 { return 8 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'CxxOfPrimary::put' cannot override 'CxxSlot::put', which is 'final'
    override fn take(self, x: i32) -> i32 { return 8 }
}

class CxxOfFull derives CxxSlot<f64> {
    override fn put(self, x: f64) -> i32 { return 9 }
    override fn take(self, x: f64) -> i32 { return 9 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'CxxOfFull::take' cannot override 'CxxSlot::take', which is 'final'
}

class CxxOfPartial derives CxxSlot<unsafe *i32> {
    override fn put(self, x: unsafe *i32) -> i32 { return 10 }
    override fn take(self, x: unsafe *i32) -> i32 { return 10 }
    // CHECK: final_method_overridden.k:[[@LINE-1]]:5: error [SC001E]: 'CxxOfPartial::take' cannot override 'CxxSlot::take', which is 'final'
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
