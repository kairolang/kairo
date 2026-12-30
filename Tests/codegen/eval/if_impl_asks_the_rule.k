// `eval if T impl I` in a generic body answers whether the instance's
// argument conforms, as a bound `T impl I` would: a conformance the compiler
// or an extension provides is found though nothing else in the program needs
// it. No function here has a bound on purpose, since one would bring the
// conformance in. Each failing check has its own exit code.

class Move {
    var a: i32 = 0
    fn Move(self) { }
    @move fn Move(self, o: Move) = default
}

struct Plain { var a: i32 = 0 }
enum Color { Red, Green }

interface Tag {
    fn tag(const self) -> i32
}

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }

    // A generic class's member asks about the class's parameter.
    pub fn copies(const self) -> bool {
        eval if T impl Copyable {
            return true
        } else {
            return false
        }
    }
}

extend <T impl Copyable> Box<T> impl Tag {
    fn tag(const self) -> i32 {
        return 2
    }
}

fn <T> copies(x: T) -> bool {
    eval if T impl Copyable {
        return true
    } else {
        return false
    }
}

fn <T> prints(x: T) -> bool {
    eval if T impl ToString {
        return true
    } else {
        return false
    }
}

fn <T> hashes(x: T) -> bool {
    eval if T impl Hash {
        return true
    } else {
        return false
    }
}

fn <T> equals(x: T) -> bool {
    eval if T impl Eq {
        return true
    } else {
        return false
    }
}

fn <T> tagged(x: T) -> bool {
    eval if T impl Tag {
        return true
    } else {
        return false
    }
}

fn <T> not_hash(x: T) -> bool {
    eval if !(T impl Hash) {
        return true
    } else {
        return false
    }
}

fn <T> chain(x: T) -> i32 {
    eval if T impl Tag {
        return 1
    } else if T impl ToString {
        return 2
    } else if T impl Copyable {
        return 3
    } else {
        return 4
    }
}

// The asking generic is reached from another one, from its taken branch, and
// from a branch inside a branch.
fn <T> outer(x: T) -> bool {
    return copies(x)
}

fn <T> under(x: T) -> bool {
    eval if sizeof T == 2 {
        return hashes(x)
    } else {
        return false
    }
}

fn <T> boxed(x: T) -> bool {
    eval if sizeof T == 8 {
        return Box<T>(x).copies()
    } else {
        return false
    }
}

fn <T> inner(x: T) -> bool {
    eval if sizeof T == 1 {
        eval if T impl ToString {
            return true
        } else {
            return false
        }
    } else {
        return false
    }
}

// The branch uses what the test grants.
fn <T> twice(const x: T) -> i32 {
    eval if T impl Copyable {
        var y = x.copy()
        return (sizeof T) as i32
    } else {
        return 0
    }
}

fn main() -> i32 {
    if !copies(7) {
        return 1
    }

    if !copies(true) {
        return 2
    }

    if !copies("a") {
        return 3
    }

    if !copies((1, 2)) {
        return 4
    }

    if !copies([1, 2] as [i32]) {
        return 5
    }

    if !copies(Plain{}) {
        return 6
    }

    if !copies(Color::Red) {
        return 7
    }

    if copies(Move()) {
        return 8
    }

    if copies((1, Move())) {
        return 9
    }

    if !prints(7) {
        return 10
    }

    if !prints(7.0) {
        return 11
    }

    if !prints("a") {
        return 12
    }

    if prints((1, 2)) {
        return 13
    }

    if !prints([1, 2] as [i32]) {
        return 14
    }

    if prints(Plain{}) {
        return 15
    }

    if !hashes(7) {
        return 20
    }

    if !hashes("a") {
        return 21
    }

    if !hashes((1, 2)) {
        return 22
    }

    if !hashes([1, 2] as [i32]) {
        return 23
    }

    if hashes(7.0) {
        return 24
    }

    if hashes(Plain{}) {
        return 25
    }

    if hashes(Move()) {
        return 26
    }

    if !equals(7) {
        return 30
    }

    if !equals("a") {
        return 31
    }

    if !equals((1, 2)) {
        return 32
    }

    if !equals([1, 2] as [i32]) {
        return 33
    }

    if equals(Plain{}) {
        return 34
    }

    if equals((1, Move())) {
        return 35
    }

    if !tagged(Box<i8>(1)) {
        return 40
    }

    if tagged(Box<Move>(Move())) {
        return 41
    }

    if tagged(7) {
        return 42
    }

    if not_hash(7) {
        return 50
    }

    if !not_hash(7.0) {
        return 51
    }

    if chain(Box<i8>(1)) != 1 {
        return 52
    }

    if chain(7) != 2 {
        return 53
    }

    if chain(Plain{}) != 3 {
        return 54
    }

    if chain(Move()) != 4 {
        return 55
    }

    if !Box<u16>(1).copies() {
        return 60
    }

    if Box<Move>(Move()).copies() {
        return 61
    }

    if !outer(7 as u32) {
        return 62
    }

    if outer(Move()) {
        return 63
    }

    if !under(7 as i16) {
        return 64
    }

    if !boxed(7 as u64) {
        return 65
    }

    if !inner(7 as u8) {
        return 66
    }

    if twice(7 as i64) != 8 {
        return 67
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
