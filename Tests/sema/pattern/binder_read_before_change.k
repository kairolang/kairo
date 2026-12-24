// What stays legal around a binder that names its payload in place: reading it and
// then changing what was matched, keeping a copy, a call that only reads, a
// change to something else, a binder that is a copy.
struct Point { pub var x: i32; pub var y: i32 }

enum State {
    Name { v: string },
    At { p: Point },
    Count { n: i64 },
    Done,
}

class Job {
    pub var state: State
    pub var ticks: i32

    fn Job(self) { self.state = State::Done; self.ticks = 0 }

    fn finish(self) { self.state = State::Done }
    fn stop(self) -> usize { self.state = State::Done; return 1 }
    fn clear(self) -> bool { self.state = State::Done; return true }
    fn look(const self) -> usize { return 1 }
}

fn add(const s: string, n: usize) -> usize { return s.size() + n }

fn then_finish(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            var n = v.size()
            j.finish()
            return n
        }
        default { return 0 }
    }
}

fn kept(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            var mine = v.copy()
            j.finish()
            return mine.size()
        }
        default { return 0 }
    }
}

fn reads_and_neighbours(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            var n = j.look()
            j.ticks += 1
            j.ticks  = 4
            return n + v.size()
        }
        default { return 0 }
    }
}

fn copies(@inout j: Job) -> i64 {
    match j.state {
        case .Count(const n) { j.finish(); return n }
        case .At(var p) { j.finish(); return p.x }
        default { return 0 }
    }
}

fn make() -> State { return State::Name { v: "made" } }

fn of_a_call(@inout j: Job) -> usize {
    match make() {
        case .Name(const v) { j.finish(); return v.size() }
        default { return 0 }
    }
}

fn last_pass(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            for c in v {
                if c == 'x' {
                    j.finish()
                    return 1
                }
            }

            return v.size()
        }
        default { return 0 }
    }
}

fn a_guard_that_reads(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where j.look() == 1 && v.size() > 2 { return v.size() }
        case .Name(const v) { return v.size() }
        default { return 0 }
    }
}

// The guard is given a copy, and the arm reads that copy.
fn a_guard_that_writes(@inout j: Job) -> i64 {
    match j.state {
        case .Count(const n) where j.stop() == n as usize { return n }
        case .At(const p) where j.look() == 1 { return p.x }
        default { return 0 }
    }
}

// A guard that fails goes on to the cases its value may match too, and no
// value is in two variants.
fn a_guard_of_another_variant(@inout j: Job) -> usize {
    match j.state {
        case .Done where j.stop() == 2 { return 0 }
        case .Name(const v) { return v.size() }
        case .Count(const n) { return n as usize }
        default { return 0 }
    }
}

fn a_guard_that_writes_before_a_var(@inout j: Job) -> i64 {
    match j.state {
        case .Count(var n) where j.stop() == 1 { n += 1; return n }
        default { return 0 }
    }
}

fn argument_before(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) { return add("a", v.size()) + j.stop() }
        default { return 0 }
    }
}

const FIXED: State = State::Count { n: 3 }

fn a_constant() -> usize {
    match FIXED {
        case .Name(const v) { return add(v, 1) + add(v, 2) }
        default { return 0 }
    }
}

fn next_state(@inout j: Job) {
    match j.state {
        case .Name(const v) { j.state = State::Count { n: v.size() as i64 } }
        default { }
    }
}

class Node {
    pub var state: State
    pub var next: *Node?

    fn Node(self) { self.state = State::Done; self.next = null }
}

fn pointer_moved_on(p: *Node) -> usize {
    var *cur = p
    match cur->state {
        case .Name(const v) {
            if cur->next? { cur = unwrap!(cur->next) }
            return v.size()
        }
        default { return 0 }
    }
}

fn another_element(@inout xs: [State]) -> usize {
    match xs[0] {
        case .Name(const v) {
            var sum = 0
            for var i: usize = 0; i < xs.size(); ++i {
                match xs[i] {
                    case .Count(const n) { sum += n as i32 }
                    default { }
                }
            }

            return v.size() + (sum as usize)
        }
        default { return 0 }
    }
}

fn count(const xs: [State]) -> usize { return xs.size() }
fn same(const x: State, const s: string) -> bool {
    match x {
        case .Name(const v) { return v == s }
        default { return false }
    }
}

// Naming the container, reading an element, a const method, a call that takes
// it `const`: none is a write, in a loop or out of one.
fn walked_again(@inout xs: [State]) -> usize {
    var n: usize = 0
    match xs[0] {
        case .Name(const v) {
            for x in xs {
                if same(x, v) { n += 1 }
            }

            for var i: usize = 0; i < xs.size(); ++i {
                if same(xs[i], v) { n += count(xs) }
            }
        }
        default { }
    }

    return n
}

fn of_a_const_vector(const xs: [State]) -> usize {
    var n: usize = 0
    match xs[0] {
        case .Name(const v) {
            for var i: usize = 0; i < xs.size(); ++i {
                if same(xs[i], v) { n += 1 }
            }
        }
        default { }
    }

    return n
}

fn of_a_map(@inout m: {string: State}) -> usize {
    var n: usize = 0
    match m["a"] {
        case .Name(const v) {
            for var i = 0; i < 2; ++i {
                if same(m["b"], v) && "a" in m { n += v.size() }
            }
        }
        default { }
    }

    return n
}

extend State {
    fn is_done(const self) -> bool {
        match self {
            case .Done { return true }
            default { return false }
        }
    }

    fn count(self, n: usize) { self = State::Count { n: n as i64 } }
}

class Row {
    pub var cells: [State]
    pub var label: string

    fn Row(self) {
        self.cells = [State::Done]
        self.label = ""
    }

    fn op () (const self, n: usize) -> usize {
        return n
    }

    fn op in (const self) -> yield i32 {
        yield 1
    }
}

// A const method, a plain read, a `for` or a call of another element takes the
// read form of the subscript, in a loop or out of one.
fn const_method_of_an_element(@inout xs: [State]) -> usize {
    match xs[0] {
        case .Name(const v) {
            if xs[1].is_done() {
                return v.size()
            }

            for var i: usize = 0; i < xs.size(); ++i {
                if xs[i].is_done() {
                    return v.size()
                }
            }

            return v.size()
        }
        default { return 0 }
    }
}

fn nested_elements(@inout rows: [Row]) -> usize {
    match rows[0].cells[0] {
        case .Name(const v) {
            if rows[1].cells[2].is_done() {
                return v.size()
            }

            var n = rows[1].label.size() + rows[1](2)
            for x in rows[1] {
                n += v.size()
            }

            for x in rows[1].cells {
                n += v.size()
            }

            return n + v.size()
        }
        default { return 0 }
    }
}

fn const_method_of_an_entry(@inout m: {string: State}) -> usize {
    match m["a"] {
        case .Name(const v) {
            if m["b"].is_done() {
                return v.size()
            }

            return 0
        }
        default { return 0 }
    }
}

class Grid {
    pub var raw: [State]

    fn Grid(self) {
        self.raw = [State::Done]
    }

    fn op [] (const self, i: usize) -> *const State {
        return const &self.raw[i]
    }

    fn op []= (self, i: usize) -> *State {
        return &self.raw[i]
    }
}

fn of_a_class_with_both_forms(@inout g: Grid) -> usize {
    match g.raw[0] {
        case .Name(const v) {
            if g[1].is_done() {
                return v.size()
            }

            return 0
        }
        default { return 0 }
    }
}

// The arguments are read before the method writes.
fn an_argument_of_another_element(@inout xs: [State]) {
    match xs[0] {
        case .Name(const v) { xs[1].count(v.size()) }
        default { }
    }
}

// A number, a `bool` or an enum with no payload is copied when the match starts,
// an element of a tuple too: no guard and no arm changes what its binder holds.
enum Color { Red, Green }

class Mix {
    pub var n:     i32
    pub var m:     i32?
    pub var color: Color
    pub var state: State

    fn Mix(self) { self.n = 1; self.color = Color::Red; self.state = State::Done }
    fn change(self) -> bool { self.n = 9; self.m = null; self.color = Color::Green; return false }
}

fn of_a_number(@inout x: Mix) -> i32 {
    match x.n {
        case 7 where x.change() { return 0 }
        case const n where x.change() { return n }
        case const n {
            var *p = const &n
            x.change()
            return n + *p
        }
    }
}

fn of_a_nullable_number(@inout x: Mix) -> i32 {
    match x.m {
        case null { return 0 }
        case const n where x.change() { return n }
        case const n { x.change(); return n }
    }
}

fn of_a_plain_enum(@inout x: Mix) -> bool {
    match x.color {
        case .Red where x.change() { return true }
        case const c { x.change(); return c == Color::Red }
    }
}

fn of_a_tuple(@inout x: Mix) -> i32 {
    match (x.n, x.color) {
        case (1, _) where x.change() { return 0 }
        case (const n, const c) {
            x.change()
            return if (c == Color::Red) => n else => 0
        }
    }
}

class Bytes {
    pub var state: State
    priv var raw: [i32]

    fn Bytes(self) { self.state = State::Done; self.raw = [] }

    @implicit fn op as (self) -> [i32;] { self.state = State::Done; return self.raw }
}

fn peek(const b: Bytes) -> usize { return 1 }

fn of_a_class_that_converts(@inout b: Bytes) -> usize {
    var n: usize = 0
    match b.state {
        case .Name(const v) {
            for var i = 0; i < 2; ++i { n += peek(b) + v.size() }
        }
        default { }
    }

    return n
}

fn show(p: *const Node) -> usize { return 1 }

fn const_pointer(p: *Node) -> usize {
    var n: usize = 0
    match p->state {
        case .Name(const v) {
            for var i = 0; i < 3; ++i { n += show(p) + v.size() }
        }
        default { }
    }

    return n
}

fn left_after_the_change(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            for var i = 0; i < 3; ++i {
                if i == 1 {
                    j.finish()
                    break
                }

                if v.size() > 4 { continue }
            }
        }
        default { }
    }

    return 0
}

struct Reply { pub var status: i32; pub var body: State = State::Done }

fn another_field(@inout r: Reply) -> usize {
    match r {
        case Reply(_, .Name(const v)) {
            r.status = 5
            return v.size()
        }
        default { return 0 }
    }
}

class Tree {
    pub var root: State

    fn Tree(self) { self.root = State::Done }

    fn chars(const self) -> yield i32 {
        match self.root {
            case .Name(const v) {
                for c in v { yield c as i32 }
                yield v.size() as i32
            }
            default { }
        }
    }
}

// A match starts from the value it finds, whatever an earlier match on the same
// place, its guards or the code between them did.
fn matched_twice(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where v.size() > 100 { return 0 }
        default { }
    }

    j.state = State::Name { v: "set between the two" }
    match j.state {
        case .Name(const v) { return v.size() }
        default { return 1 }
    }
}

fn matched_after_a_writing_guard(@inout j: Job) -> usize {
    match j.state {
        case .Count(const n) where j.stop() == n as usize { return 0 }
        default { }
    }

    match j.state {
        case .Name(const v) { return v.size() }
        default { return 1 }
    }
}

fn matched_again_in_the_arm(@inout j: Job) -> usize {
    match j.state {
        case .Count(const n) where n > 5 {
            j.state = State::Name { v: "set in the arm" }
            match j.state {
                case .Name(const v) { return v.size() }
                default { return 1 }
            }
        }
        default { return 0 }
    }
}

fn matched_in_a_guard(@inout j: Job) -> usize {
    match j.state {
        case .Count(_) where j.clear() && (match j.state {
            case .Name(const v) => v.size() > 2
            default => false
        }) { return 1 }
        default { return 0 }
    }
}

// An enum of one variant without a payload has one value and no byte.
enum One { Only }

enum Held { P { o: One }, Free }

extend Held {
    fn drop_it(self) -> bool { self = Held::Free; return true }
}

fn eat_held(h: Held) { }

fn of_no_byte(@inout h: Held) -> bool {
    match h {
        case .P(const o) where h.drop_it() && false { return o == One::Only }
        case .P(const o) { h.drop_it(); return o == One::Only }
        default { return false }
    }
}

fn of_no_byte_moved(from: Held) -> bool {
    var h = from
    match h {
        case .P(const o) { eat_held(h); return o == One::Only }
        default { return false }
    }
}

// A binder of a nullable of such an enum is a copy.
enum Perhaps { P { o: One? }, Free, N { s: string } }

fn of_a_nullable_of_no_byte(@inout p: Perhaps) -> bool {
    match p {
        case .P(const o) { p = Perhaps::Free; return o? }
        default { return false }
    }
}

// With a payload that owns what it holds, the call takes `h` away.
enum Lone { P { o: One }, Free, N { s: string } }

fn eat_lone(h: Lone) { }

fn of_no_byte_moved_away(from: Lone) -> bool {
    var h = from
    match h {
        case .P(const o) { eat_lone(h); return o == One::Only }
        default { return false }
    }
}

// The second guard only reads: what the first one wrote reaches no arm but
// those a `Name` can go on to.
fn past_a_guard_that_reads(@inout j: Job) -> i64 {
    match j.state {
        case .Name(_) where j.clear() && j.look() == 2 { return 1 }
        case _ where j.look() == 7 { return 2 }
        case .Count(const n) { return n }
        case .At(const p) { return p.x }
        default { return 0 }
    }
}

// Where the guard is true it wrote nothing.
fn a_guard_that_writes_and_fails(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where v.size() > 2 || j.clear() && false { return v.size() }
        default { return 0 }
    }
}

fn counted(@inout n: i32) -> bool { n += 1; return true }

fn a_guard_of_another_field(@inout r: Reply) -> usize {
    match r {
        case Reply(_, .Name(const v)) where counted(&r.status) { return v.size() }
        case Reply(_, .At(var p)) where counted(&r.status) { return p.x as usize }
        case _ { return 0 }
    }
}

fn an_earlier_guard_of_another_field(@inout r: Reply) -> usize {
    match r {
        case Reply(_, .Name(_)) where counted(&r.status) && r.status == 7 { return 1 }
        case Reply(_, .At(_)) where counted(&r.status) && r.status == 7 { return 2 }
        case Reply(_, .Name(const v)) { return v.size() }
        case Reply(_, .At(var p)) { return p.x as usize }
        case _ { return 0 }
    }
}

enum Outer { In { s: State }, Empty }

fn emptied_outer(@inout o: Outer) -> bool { o = Outer::Empty; return true }

fn a_guard_that_always_fails(@inout o: Outer) -> usize {
    match o {
        case .In(const s) {
            match s {
                case .Count(_) where emptied_outer(&o) && false { return 1 }
                case .Name(const v) { return v.size() }
                default { return 0 }
            }
        }
        default { return 0 }
    }
}

class Desk {
    pub var reply: Reply
    pub var seen:  i32

    fn Desk(self) { self.reply = Reply { status: 1, body: State::Name { v: "first" } }; self.seen = 0 }
}

fn behind_a_pointer_a_guard_of_another_field() -> usize {
    var d  = Desk()
    var *p = &d
    match p->reply {
        case Reply(_, .Name(const v)) where counted(&d.reply.status) { return v.size() }
        case Reply(_, .Name(const v)) { return v.size() }
        case _ { return 0 }
    }
}

fn emptied(@inout s: State) -> bool { s = State::Done; return true }

// `p` points at `b` where it is matched.
fn a_pointer_given_another_value() -> usize {
    var a  = Desk()
    var b  = Desk()
    var *p = &a
    p = &b
    match p->reply {
        case Reply(1, .Name(const v)) { a.reply.body = State::Done; return v.size() }
        case Reply(_, .Name(const v)) where b.seen == 0 { a.reply.body = State::Done; return v.size() }
        case Reply(_, .Name(const v)) where emptied(&a.reply.body) { return v.size() }
        case _ { return 0 }
    }
}

fn an_earlier_guard_at_the_place_a_pointer_left() -> usize {
    var a  = Desk()
    var b  = Desk()
    var *p = &a
    p = &b
    match p->reply {
        case Reply(_, .Name(_)) where emptied(&a.reply.body) && a.reply.status == 7 { return 1 }
        case Reply(_, .Name(const v)) { return v.size() }
        case _ { return 0 }
    }
}

// Another field of a generic record, by the arm's guard or an earlier one.
struct <T> Parcel { pub var code: i32; pub var body: T }

fn a_guard_of_another_generic_field(@inout r: Parcel<State>) -> usize {
    match r {
        case Parcel(_, .Name(const v)) where counted(&r.code) && v.size() > 90 { return v.size() }
        case Parcel(_, .Name(const v)) { return v.size() }
        case Parcel(_, .At(var p)) where counted(&r.code) { return p.x as usize }
        case _ { return 0 }
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error [
