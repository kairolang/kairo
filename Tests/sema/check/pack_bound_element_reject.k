// Every element of a type pack must meet the pack's `impl` bound, checked
// at the call as a single `<T impl I>` argument is: an element that does
// not conform is SC162E at the call, with the bound noted, whichever
// position it has. A pack whose elements all conform is accepted. A
// `derives` bound on a pack is held per element the same way (SC156E).
interface Named {
    fn op as(const self) -> string
}

class Tag {
    pub fn Tag(self) { }
    pub fn op as(const self) -> string = "tag"
}

class Plain {
    pub fn Plain(self) { }
}

fn <...T impl Named> show(...args: T) -> usize {
    var n: usize = 0
    for a in args {
        n += (a as string).size()
    }

    return n
}

fn ok() -> usize {
    return show(Tag(), Tag())
}

fn first() -> usize {
    return show(Plain(), Tag())
    // CHECK: pack_bound_element_reject.k:[[@LINE-1]]:{{[0-9]+}}: error [SC162E]: 'Plain' does not conform to 'Named'
    // CHECK: pack_bound_element_reject.k:19:{{[0-9]+}}: note [{{[A-Z0-9]+}}N]: required by this bound
}

fn last() -> usize {
    return show(Tag(), Plain())
    // CHECK: pack_bound_element_reject.k:[[@LINE-1]]:{{[0-9]+}}: error [SC162E]: 'Plain' does not conform to 'Named'
}

// i32's `op as -> string` (the primitives' ToString extension) meets Named
fn primitive() -> usize {
    return show(1, Tag())
}

class Base {
    pub fn Base(self) { }
}

class Kid derives Base {
    pub fn Kid(self) { }
}

fn <...T derives Base> family(...args: T) -> i32 {
    return 0
}

fn kin() -> i32 {
    return family(Kid(), Kid())
}

fn stranger() -> i32 {
    return family(Kid(), Tag())
    // CHECK: pack_bound_element_reject.k:[[@LINE-1]]:{{[0-9]+}}: error [SC156E]: 'Tag' does not derive 'Base'
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
