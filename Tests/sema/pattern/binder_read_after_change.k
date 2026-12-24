// A `const` binder of a payload that is no plain value, and a `var` one of a
// type that cannot be copied, name the payload where it lies. Reading one after
// something may have changed what was matched is an error, however the change is
// written: an assignment, a call that takes the owner as a mutable `self`, a
// guard, an argument typed after the binder, the last pass of a loop.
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

fn by_assignment(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            j.state = State::Done
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn by_method(@inout j: Job) -> usize {
    match j.state {
        case .Name(var v) {
            j.finish()
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn struct_payload(@inout j: Job) -> i32 {
    match j.state {
        case .At(const p) {
            j.finish()
            return p.x
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn by_later_argument(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) { return add(v, j.stop()) }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        default { return 0 }
    }
}

fn in_a_match_value(@inout j: Job) -> usize {
    return match j.state {
        case .Name(const v) => j.stop() + v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        default => 0
    }
}

fn by_its_guard(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where j.clear() { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
// DIAG: note [I900N]: 'j.state' may be changed here
// DIAG: note [I900N]: a guard that may change 'j.state' runs before this arm reads 'v' from it; test inside the arm, or match a copy
        default { return 0 }
    }
}

fn by_an_earlier_guard(@inout j: Job) -> i64 {
    match j.state {
        case .Count(const n) where j.clear() { return 1 }
        case .Count(const n) { return n }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'n' is read after a change to 'j.state', which it was matched in
// DIAG: note [I900N]: 'j.state' may be changed here
// DIAG: note [I900N]: a guard that may change 'j.state' runs before this arm reads 'n' from it; test inside the arm, or match a copy
        default { return 0 }
    }
}

fn whole_value(s: string) -> usize {
    var t = s
    match t {
        case "x" { return 0 }
        case const v {
            t = "changed"
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 't', which it was matched in
        }
    }
}

enum Outer { In { s: State }, Empty }

fn nested_pattern(@inout o: Outer) -> usize {
    match o {
        case .In(.Name(const v)) {
            o = Outer::Empty
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'o', which it was matched in
        }
        default { return 0 }
    }
}

fn nested_match(@inout o: Outer) -> usize {
    match o {
        case .In(const s) {
            match s {
                case .Name(const v) {
                    o = Outer::Empty
                    return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'o', which it was matched in
                }
                default { return 0 }
            }
        }
        default { return 0 }
    }
}

fn next_pass(@inout j: Job) -> usize {
    var n: usize = 0
    match j.state {
        case .Name(const v) {
            for var i = 0; i < 2; ++i {
                n += v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
                j.finish()
            }
        }
        default { }
    }

    return n
}

fn while_walked(@inout j: Job) -> i32 {
    var n = 0
    match j.state {
        case .Name(const v) {
            for c in v {
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
                n += 1
                j.finish()
            }
        }
        default { }
    }

    return n
}

fn at_the_exit(@inout j: Job) -> usize {
    var n: usize = 0
    match j.state {
        case .Name(const v) {
            finally { n = v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
            j.finish()
        }
        default { }
    }

    return n
}

fn through_a_pointer(p: *Job) -> usize {
    match p->state {
        case .Name(const v) {
            p->finish()
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'p->state', which it was matched in
        }
        default { return 0 }
    }
}

fn an_element(@inout xs: [State]) -> usize {
    match xs[0] {
        case .Name(const v) {
            xs[0] = State::Done
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0]', which it was matched in
        }
        default { return 0 }
    }
}

var shared: State = State::Done

fn say() { }

fn a_global() -> usize {
    match shared {
        case .Name(const v) {
            say()
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'shared', which it was matched in
// DIAG: note [I900N]: 'shared' is global: this call may change it
        }
        default { return 0 }
    }
}

enum <T> Slot { Full { v: T }, Free }

fn <T> generic(@inout s: Slot<T>, const o: T) -> bool {
    match s {
        case .Full(const v) {
            s = Slot<T>::Free
            return &v == &o
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 's', which it was matched in
        }
        default { return false }
    }
}

fn instance() -> bool {
    var s = Slot<i32>::Full { v: 1 }
    return generic(&s, 2)
}

fn reset(p: *Job) { p->state = State::Done }

fn pointer_in_a_container(const ps: [*Job]) -> usize {
    var n: usize = 0
    match ps[0]->state {
        case .Name(const v) {
            for var i = 0; i < 2; ++i {
                n += v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'ps[0]->state', which it was matched in
                reset(ps[0])
            }
        }
        default { }
    }

    return n
}

fn wipe(xs: [State;]) { }

fn a_mutable_slice(@inout xs: [State]) -> usize {
    var n: usize = 0
    match xs[0] {
        case .Name(const v) {
            for var i = 0; i < 2; ++i {
                n += v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0]', which it was matched in
                wipe(xs)
            }
        }
        default { }
    }

    return n
}

fn by_continue(@inout j: Job) -> usize {
    var n: usize = 0
    match j.state {
        case .Name(const v) {
            for var i = 0; i < 3; ++i {
                if i == 0 {
                    j.finish()
                    continue
                }

                n += v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
            }
        }
        default { }
    }

    return n
}

fn after_the_loop(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            for var i = 0; i < 3; ++i { j.finish() }
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn after_an_inner_loop(@inout j: Job) -> usize {
    var n: usize = 0
    match j.state {
        case .Name(const v) {
            while n < 100 {
                n += v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
                for var i = 0; i < 3; ++i { j.finish() }
            }
        }
        default { }
    }

    return n
}

struct Failed { pub var code: i32 }

fn may_fail() panic -> i32 { panic Failed { code: 1 } }

fn in_a_catch(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            try {
                j.finish()
                may_fail()
            } catch {
                return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
            }

            return 0
        }
        default { return 0 }
    }
}

fn after_a_finally(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) {
            {
                finally { j.finish() }
            }

            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

// A new value of a class that owns what its `op ->` points at frees the old one.
class Owner {
    priv var p: *Job

    fn Owner(self) { self.p = @create Job() }
    @move fn Owner(self, other: Self) { self.p = other.p; other.p = @create Job() }
    fn op -> (self) -> *Job { return self.p }
    fn op finally (self) { self.p->finish() }
}

fn an_owner(@inout b: Owner) -> usize {
    match b->state {
        case .Name(const v) {
            b = Owner()
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'b->state', which it was matched in
        }
        default { return 0 }
    }
}

struct Reply { pub var status: i32; pub var body: State = State::Done }

fn the_same_field(@inout r: Reply) -> usize {
    match r {
        case Reply(_, .Name(const v)) {
            r.body = State::Done
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'r.body', which it was matched in
        }
        default { return 0 }
    }
}

extend State {
    fn finish(self) { self = State::Done }
    fn is_done(const self) -> bool {
        match self {
            case .Done { return true }
            default { return false }
        }
    }
}

// Another element of the same container: the index is not known, so a method
// that takes it as a mutable `self` may write the one that was matched.
fn another_element(@inout xs: [State]) -> usize {
    match xs[0] {
        case .Name(const v) {
            if xs[1].is_done() { return v.size() }
            xs[1].finish()
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0]', which it was matched in
        }
        default { return 0 }
    }
}

fn another_element_in_a_loop(@inout xs: [State]) -> usize {
    var n: usize = 0
    match xs[0] {
        case .Name(const v) {
            for var i: usize = 0; i < xs.size(); ++i {
                n += v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'xs[0]', which it was matched in
                xs[i].finish()
            }
        }
        default { }
    }

    return n
}

fn another_entry(@inout m: {string: [State]}) -> usize {
    match m["a"][0] {
        case .Name(const v) {
            m["b"].clear()
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'm["a"][0]', which it was matched in
        }
        default { return 0 }
    }
}

// The entry is made, and the table may move, before the argument is read.
fn an_argument_of_another_entry(@inout m: {string: [State]}) {
    match m["a"][0] {
        case .Name(const v) { m["b"].push(State::Name { v: v.copy() }) }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'm["a"][0]', which it was matched in
        default { }
    }
}

// The element of a tuple that is an enum with a payload is read where it lies.
fn a_tuple_element(@inout j: Job, n: i32) -> usize {
    match (n, j.state) {
        case (const k, .Name(const v)) {
            j.finish()
            return v.size() + (k as usize)
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn both(a: bool, b: bool) -> bool { return a && b }

// A guard that writes, then matches the same value again under a guard: the
// inner match starts from what was written, the outer arms do not.
fn matched_again_by_its_guard(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where j.clear() && (match j.state {
            case .Done where j.look() == 1 => true
            default => false
        }) {
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
// DIAG: note [I900N]: 'j.state' may be changed here
        }
        default { return 0 }
    }
}

fn matched_again_by_an_earlier_guard(@inout j: Job) -> i64 {
    match j.state {
        case .Count(const n) where both(j.clear(), match j.state {
            case .Done where j.look() == 1 => true
            default => false
        }) { return n * 10 }
        case .Count(const n) { return n }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'n' is read after a change to 'j.state', which it was matched in
// DIAG: note [I900N]: 'j.state' may be changed here
        default { return -1 }
    }
}

fn matched_again_after_an_earlier_guard(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where j.clear() && j.look() == 2 { return 1 }
        case .Name(const v) where (match j.state {
            case .Done where j.look() == 1 => true
            default => false
        }) {
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
// DIAG: note [I900N]: 'j.state' may be changed here
        }
        default { return 0 }
    }
}

enum Act { Run { f: fn() -> i64 }, Idle }

class Runner {
    pub var act: Act
    pub var ticks: i64

    fn Runner(self) { self.act = Act::Idle; self.ticks = 0 }
    fn tick(self) { self.ticks += 1 }
}

// An `fn` value owns the closure it holds, so its binder is no copy.
fn a_closure(@inout r: Runner) -> i64 {
    match r.act {
        case .Run(const f) {
            r.tick()
            return f()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'f' is read after a change to 'r.act', which it was matched in
// DIAG: note [I900N]: 'f' names the value inside 'r.act', not a copy of it; read it before the change{{$}}
        }
        default { return -1 }
    }
}

// A binder of a nullable `fn` value: whether it can be copied is known when it runs.
enum Later { Run { f: (fn() -> i64)? }, Idle }

class Waiting {
    pub var act: Later
    pub var ticks: i64

    fn Waiting(self) { self.act = Later::Idle; self.ticks = 0 }
    fn tick(self) { self.ticks += 1 }
}

fn a_nullable_closure(@inout w: Waiting) -> i64 {
    match w.act {
        case .Run(const f) {
            w.tick()
            return if f? => f() else => -2
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'f' is read after a change to 'w.act', which it was matched in
// DIAG: note [I900N]: 'f' names the value inside 'w.act', not a copy of it; read it before the change{{$}}
        }
        default { return -1 }
    }
}

// Another guard between the one that writes and the arm it falls through to.
fn past_a_guard_that_reads(@inout j: Job) -> i64 {
    match j.state {
        case .Count(_) where j.clear() && j.look() == 2 { return 1 }
        case _ where j.look() == 7 { return 2 }
        case .Name(const v) { return v.size() as i64 }
        case .Count(const n) { return n }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'n' is read after a change to 'j.state', which it was matched in
// DIAG: note [I900N]: a guard that may change 'j.state' runs before this arm reads 'n' from it; test inside the arm, or match a copy
        default { return 0 }
    }
}

// The guard reads the payload itself: a `var` binder is copied for the arm.
fn a_var_binder_in_its_guard(@inout j: Job) -> i32 {
    match j.state {
        case .At(var p) where j.clear() && p.x == 1 { return 1 }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'j.state', which it was matched in
        default { return 0 }
    }
}

fn a_var_binder_after_its_guard(@inout j: Job) -> i32 {
    match j.state {
        case .At(var p) where j.clear() { return p.x }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'p' is read after a change to 'j.state', which it was matched in
// DIAG: note [I900N]: a guard that may change 'j.state' runs before this arm reads 'p' from it; test inside the arm, or match a copy
        default { return 0 }
    }
}

fn emptied(@inout s: State) -> bool { s = State::Done; return true }
fn counted(@inout n: i32) -> bool { n += 1; return true }

fn a_field_its_guard_wrote(@inout r: Reply) -> usize {
    match r {
        case Reply(_, .Name(const v)) where emptied(&r.body) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'r.body', which it was matched in
// DIAG: note [I900N]: a guard that may change 'r.body' runs before this arm reads 'v' from it; test inside the arm, or match a copy
        case _ { return 0 }
    }
}

fn a_field_an_earlier_guard_wrote(@inout r: Reply) -> usize {
    match r {
        case Reply(_, .Name(_)) where counted(&r.status) && emptied(&r.body) && r.status == 7 { return 1 }
        case Reply(_, .Name(const v)) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'r.body', which it was matched in
// DIAG: note [I900N]: a guard that may change 'r.body' runs before this arm reads 'v' from it; test inside the arm, or match a copy
        case _ { return 0 }
    }
}

fn the_whole_record(@inout r: Reply) -> i32 {
    match r {
        case Reply(1, _) where counted(&r.status) && r.status == 7 { return 1 }
        case const all { return all.status }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'all' is read after a change to 'r', which it was matched in
// DIAG: note [I900N]: a guard that may change 'r' runs before this arm reads 'all' from it; test inside the arm, or match a copy
    }
}

fn emptied_outer(@inout o: Outer) -> bool { o = Outer::Empty; return true }

// The value matched is itself a binder, and the guard is never true.
fn by_a_guard_that_always_fails(@inout o: Outer) -> usize {
    match o {
        case .In(const s) {
            match s {
                case .Name(_) where emptied_outer(&o) && false { return 1 }
                case .Name(const v) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'o', which it was matched in
// DIAG: note [I900N]: a guard that may change 'o' runs before this arm reads 'v' from it; test inside the arm, or match a copy
                default { return 0 }
            }
        }
        default { return 0 }
    }
}

fn by_the_guard_of_an_inner_match(@inout o: Outer) -> usize {
    match o {
        case .In(const s) where s.is_done() == false {
            match s {
                case .Name(const v) where emptied_outer(&o) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'o', which it was matched in
                default { return 0 }
            }
        }
        default { return 0 }
    }
}

fn matched_by_the_arm(@inout o: Outer) -> bool {
    match o {
        case .In(const s) where emptied_outer(&o) && (match o { case .Empty where always() => true default => false }) {
            return match s { case .Done => true default => false }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 's' is read after a change to 'o', which it was matched in
        }
        default { return false }
    }
}

fn always() -> bool { return true }

// The match inside the guard has no guard of its own.
fn matched_again_without_a_guard(@inout j: Job) -> i64 {
    match j.state {
        case .Count(_) where both(j.clear(), match j.state { case .Count(7) => true default => false }) { return 1 }
        case .Count(const n) { return n }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'n' is read after a change to 'j.state', which it was matched in
        default { return -1 }
    }
}

// The write is in the guard of a match in the guard of a match in the guard.
fn three_deep(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where (match j.state {
            case .Name(_) where (match j.state { case .Name(_) where j.clear() => true default => false }) => true
            default => false
        }) {
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn in_an_arm_of_the_guard(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where (match j.state { case .Name(_) => j.clear() default => false })
            && (match j.state { case .Done where j.look() == 1 => true default => false }) {
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

// The match inside the guard writes and fails: its own arm and the next one.
fn by_a_guard_of_the_guard(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where (match j.state { case .Name(_) where j.clear() => false default => true }) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        case .Name(const v) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        default { return 0 }
    }
}

fn by_a_negated_guard(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where !j.clear() { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        default { return 0 }
    }
}

fn after_a_match_in_the_arm(@inout j: Job) -> usize {
    match j.state {
        case .Name(const v) where j.look() == 1 {
            match j.state {
                case .Name(_) where j.clear() { }
                default { }
            }

            match j.state { default { } }
            return v.size()
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        }
        default { return 0 }
    }
}

fn by_a_closure() -> usize {
    var j = Job()
    var g = fn ()|*j| -> bool { return j->clear() }
    match j.state {
        case .Name(const v) where g() { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        default { return 0 }
    }
}

fn by_a_pointer() -> usize {
    var j  = Job()
    var *p = &j
    match j.state {
        case .Name(const v) where p->clear() { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'j.state', which it was matched in
        default { return 0 }
    }
}

class Desk {
    pub var reply: Reply
    pub var seen:  i32

    fn Desk(self) { self.reply = Reply { status: 1, body: State::Name { v: "first" } }; self.seen = 0 }
}

fn behind_a_pointer_its_guard_wrote() -> usize {
    var d  = Desk()
    var *p = &d
    match p->reply {
        case Reply(_, .Name(const v)) where emptied(&d.reply.body) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'd.reply.body', which it was matched in
// DIAG: note [I900N]: a guard that may change 'd.reply.body' runs before this arm reads 'v' from it; test inside the arm, or match a copy
        case _ { return 0 }
    }
}

fn behind_a_pointer_an_earlier_guard_wrote() -> usize {
    var d  = Desk()
    var *p = &d
    match p->reply {
        case Reply(_, .Name(_)) where emptied(&d.reply.body) && d.reply.status == 7 { return 1 }
        case Reply(_, .Name(const v)) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'd.reply.body', which it was matched in
        case _ { return 0 }
    }
}

// The pointer is to a field of what another one points at.
fn behind_a_pointer_to_a_field() -> usize {
    var d  = Desk()
    var *p = &d
    var *q = &p->reply
    match q->body {
        case .Name(const v) where emptied(&d.reply.body) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'd.reply.body', which it was matched in
        default { }
    }

    match *q {
        case Reply(_, .Name(const v)) where emptied(&d.reply.body) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'd.reply.body', which it was matched in
        case _ { return 0 }
    }
}

struct <T> Parcel { pub var code: i32; pub var body: T }

fn a_generic_field_an_earlier_guard_wrote(@inout r: Parcel<State>) -> usize {
    match r {
        case Parcel(_, .Name(_)) where counted(&r.code) && emptied(&r.body) && r.code == 7 { return 1 }
        case Parcel(_, .Name(const v)) { return v.size() }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 'r.body', which it was matched in
        case _ { return 0 }
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
