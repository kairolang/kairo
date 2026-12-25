// Two elements of a list named by different numbers do not meet: a binder matched in one
// outlives a write to the other. One matched in a field of an element outlives a write to
// another field of it, and one matched through a pointer in a list outlives a new list.

import std::io::println

enum State { Name { v: string }, Done }
struct Reply { pub var status: i32; pub var body: State = State::Done }

struct Card {
    pub var status: i32      = 1
    pub var body:   State    = State::Done
    pub var notes:  [string] = []
}

class Node {
    pub var reply: Reply
    pub var kids:  [Node]

    fn Node(self, const s: string) {
        self.reply = Reply { status: 1, body: State::Name { v: s.copy() } }
    }
}

extend State {
    fn finish(self) {
        self = State::Done
    }

    fn is_done(const self) -> bool {
        match self {
            case .Done { return true }
            default    { return false }
        }
    }
}

fn emptied(@inout s: State) -> bool {
    s = State::Done
    return true
}

fn in_the_arm(@inout n: Node) -> usize {
    match n.kids[0].reply {
        case Reply(_, .Name(const v)) {
            n.kids[1].reply.body = State::Done
            return v.size()
        }
        case _ { return 0 }
    }
}

fn in_the_guard(@inout n: Node) -> usize {
    match n.kids[0].reply.body {
        case .Name(const v) where emptied(&n.kids[1].reply.body) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn all_of_the_other(@inout n: Node) -> usize {
    match n.kids[0].reply.body {
        case .Name(const v) {
            n.kids[1] = Node("another")
            return v.size()
        }
        case _ { return 0 }
    }
}

fn another_element(@inout xs: [State]) -> usize {
    match xs[0] {
        case .Name(const v) {
            if xs[1].is_done() {
                return v.size()
            }

            xs[1].finish()
            return v.size()
        }
        default { return 0 }
    }
}

fn of_an_array(@inout a: [State; 2]) -> usize {
    match a[1] {
        case .Name(const v) {
            a[0] = State::Done
            return v.size()
        }
        case _ { return 0 }
    }
}

fn of_a_list_in_an_element(@inout n: Node) -> usize {
    match n.kids[0].kids[0].reply.body {
        case .Name(const v) {
            n.kids[1].kids.clear()
            n.kids[0].kids[1].reply.status = 2
            return v.size()
        }
        case _ { return 0 }
    }
}

fn a_new_list_of_pointers(a: *Node, b: *Node) -> usize {
    var ps: [*Node] = [a, b]
    match ps[0]->reply.body {
        case .Name(const v) {
            ps = [b]
            return v.size() + ps.size()
        }
        case _ { return 0 }
    }
}

fn a_worklist(root: *Node) -> usize {
    var work: [[*Node]] = [[root]]
    var n:    usize     = 0
    while work.size() > 0 {
        var i = work.size() - 1
        match work[i][0]->reply.body {
            case .Name(const v) {
                work = []
                n += v.size()
            }
            case _ { work = [] }
        }
    }

    return n
}

fn another_field_of_it(@inout xs: [Card]) -> usize {
    match xs[0].body {
        case .Name(const v) {
            xs[0].status = 2
            xs[0].status += 1
            xs[0].notes.push("n")
            return v.size() + xs[0].notes.size()
        }
        case _ { return 0 }
    }
}

fn another_field_of_each(@inout xs: [Card]) -> usize {
    var n: usize = 0
    for i in 0 as usize..xs.size() {
        match xs[i].body {
            case .Name(const v) {
                xs[i].status += 1
                n += v.size()
            }
            case _ { }
        }
    }

    return n
}

fn the_next_state_of_each(@inout xs: [Card]) -> usize {
    var n: usize = 0
    for i in 0 as usize..xs.size() {
        match xs[i].body {
            case .Name(const v) {
                n += v.size()
                xs[i].body = State::Name { v: f"{v}+{v}" }
            }
            case _ { }
        }
    }

    return n
}

fn tree() -> Node {
    var n = Node("root")
    for i in 0 as usize..2 {
        n.kids.push(Node("first"))
        n.kids[i].kids.push(Node("one"))
        n.kids[i].kids.push(Node("two"))
    }

    return n
}

fn main() -> i32 {
    var n = tree()
    println(f"{in_the_arm(&n)} {in_the_guard(&n)} {all_of_the_other(&n)}")
    var a: [State; 2] = [State::Name { v: "zero" }, State::Name { v: "eleven" }]
    var m             = tree()
    println(f"{of_an_array(&a)} {of_a_list_in_an_element(&m)}")
    var xs: [State] = [State::Name { v: "four" }, State::Name { v: "x" }]
    println(f"{another_element(&xs)} {xs[0].is_done()} {xs[1].is_done()}")
    var three = Node("three")
    var x     = Node("x")
    println(f"{a_new_list_of_pointers(&three, &x)} {a_worklist(&three)}")
    var cards: [Card] = [
        Card { body: State::Name { v: "four" } },
        Card { body: State::Name { v: "x" } },
    ]

    println(
        f"{another_field_of_it(&cards)} {another_field_of_each(&cards)} {cards[0].status}",
    )

    println(
        f"{the_next_state_of_each(&cards)} {the_next_state_of_each(&cards)}",
    )

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 5 5 5
// CHECK-NEXT: 6 3
// CHECK-NEXT: 4 false true
// CHECK-NEXT: 6 5
// CHECK-NEXT: 5 5 4
// CHECK-NEXT: 5 12
