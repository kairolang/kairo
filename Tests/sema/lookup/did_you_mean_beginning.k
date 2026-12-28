// A name with nothing near it by spelling gets a "did you mean" note for the
// one visible name it begins: an interface an `extend` implements, one that
// bounds a parameter, a free name, a member of a class. No note: a beginning
// of two names, one that is less than two thirds of the name. A name near by
// spelling comes before a longer one the typed name begins.

interface Rendering {
    fn draw(self) -> i32
}

class Shelf {
    pub var books: i32
    pub fn Shelf(self, n: i32) { self.books = n }
    pub fn volume_of(const self) -> i32 { return self.books }
}

extend Shelf impl Render {
    fn draw(self) -> i32 { return 1 }
}

fn <T impl Render> bounded(t: T) -> i32 {
    return 0
}

fn frobnicate(n: i32) -> i32 { return n }

fn free_name() -> i32 {
    return frobnic(1)
}

fn member(s: Shelf) -> i32 {
    return s.volume()
}

fn wobble_in() -> i32 { return 1 }
fn wobble_up() -> i32 { return 2 }

fn two_names() -> i32 {
    return wobble()
}

fn pickle_jar() -> i32 { return 3 }

fn too_little() -> i32 {
    return pickle()
}

fn gadget() -> i32 { return 4 }
fn gadgets_a() -> i32 { return 5 }

fn near_first() -> i32 {
    return gadge()
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=R078N
// CHECK:      did_you_mean_beginning.k:17:19: error [R021E]: unknown type name 'Render'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_beginning.k":{17:19-17:25}:"Rendering"
// CHECK-NEXT: did_you_mean_beginning.k:17:19: note [R078N]: did you mean 'Rendering'?
// CHECK-NEXT: did_you_mean_beginning.k:7:11: note [R078N]: 'Rendering' is declared here
// CHECK-NEXT: did_you_mean_beginning.k:21:12: error [R021E]: unknown type name 'Render'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_beginning.k":{21:12-21:18}:"Rendering"
// CHECK-NEXT: did_you_mean_beginning.k:21:12: note [R078N]: did you mean 'Rendering'?
// CHECK-NEXT: did_you_mean_beginning.k:7:11: note [R078N]: 'Rendering' is declared here
// CHECK-NEXT: did_you_mean_beginning.k:28:12: error [R020E]: use of undeclared identifier 'frobnic'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_beginning.k":{28:12-28:19}:"frobnicate"
// CHECK-NEXT: did_you_mean_beginning.k:28:12: note [R078N]: did you mean 'frobnicate'?
// CHECK-NEXT: did_you_mean_beginning.k:25:4: note [R078N]: 'frobnicate' is declared here
// CHECK-NEXT: did_you_mean_beginning.k:32:14: error [R025E]: no member named 'volume' in 'Shelf'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_beginning.k":{32:14-32:20}:"volume_of"
// CHECK-NEXT: did_you_mean_beginning.k:32:14: note [R078N]: did you mean 'volume_of'?
// CHECK-NEXT: did_you_mean_beginning.k:14:12: note [R078N]: 'volume_of' is declared here
// CHECK-NEXT: did_you_mean_beginning.k:39:12: error [R020E]: use of undeclared identifier 'wobble'
// CHECK-NEXT: did_you_mean_beginning.k:45:12: error [R020E]: use of undeclared identifier 'pickle'
// CHECK-NEXT: did_you_mean_beginning.k:52:12: error [R020E]: use of undeclared identifier 'gadge'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_beginning.k":{52:12-52:17}:"gadget"
// CHECK-NEXT: did_you_mean_beginning.k:52:12: note [R078N]: did you mean 'gadget'?
// CHECK-NEXT: did_you_mean_beginning.k:48:4: note [R078N]: 'gadget' is declared here
