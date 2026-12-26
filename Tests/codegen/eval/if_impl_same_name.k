// Two interfaces that bound T ask for one name with one signature. In the
// taken branch of `eval if T impl I` the call is I's; the innermost condition
// decides. Requirements that differ in their parameters stay callable side by
// side.

interface First {
    static eval fn size() -> i32
    fn get(const self) -> i32
    fn put(const self, x: i32) -> i32
}
interface Second {
    static eval fn size() -> i32
    fn get(const self) -> i32
    fn put(const self, x: string) -> i32
}
interface Third {
    static eval fn size() -> i32
}
interface Other {
    fn other(const self) -> i32
}

// a `Second` by another name
interface Sub derives Second {
    fn sub(const self) -> i32
}

class One impl First {
    static eval fn size() -> i32 { return 1 }
    fn get(const self) -> i32 { return 10 }
    fn put(const self, x: i32) -> i32 { return x }
}
class All impl First, Sub, Third, Other {
    static eval fn size() -> i32 { return 8 }
    fn get(const self) -> i32 { return 9 }
    fn put(const self, x: i32) -> i32 { return x }
    fn put(const self, x: string) -> i32 { return x.size() as i32 }
    fn other(const self) -> i32 { return 5 }
    fn sub(const self) -> i32 { return 6 }
}

fn <T> size_expr() -> i32 requires T impl First {
    return eval if T impl Second => T::size() else => T::size() + 100
}

fn <T> size_stmt() -> i32 requires T impl First {
    eval if T impl Second {
        return T::size()
    } else {
        return T::size() + 100
    }
}

fn <T impl First> get_stmt(const t: T) -> i32 {
    eval if T impl Second {
        return t.get()
    }

    return t.get() + 100
}

// each condition gives `size`: the inner one's is called
fn <T> nested() -> i32 requires T impl First {
    eval if T impl Second {
        eval if (T impl Third) {
            return T::size() + 20
        }

        return T::size()
    }

    return 0
}

// the inner condition has no `get`, so the outer one's is called
fn <T> outer_gives(const t: T) -> i32 requires T impl First {
    eval if T impl Second {
        eval if T impl Other {
            return t.get() + t.other()
        }
    }

    return 0
}

// through an interface that derives the one that asks for it
fn <T> derived(const t: T) -> i32 requires T impl First {
    eval if T impl Sub {
        return t.get() + t.sub()
    }

    return 0
}

fn <T> both_puts(const t: T) -> i32 requires T impl First {
    eval if T impl Second {
        return t.put(30) + t.put("four")
    }

    return 0
}

fn main() -> i32 {
    if size_expr<All>() != 8 { return 1 }
    if size_expr<One>() != 101 { return 2 }
    if size_stmt<All>() != 8 { return 3 }
    if size_stmt<One>() != 101 { return 4 }
    if get_stmt(All()) != 9 { return 5 }
    if get_stmt(One()) != 110 { return 6 }
    if nested<All>() != 28 { return 7 }
    if outer_gives(All()) != 14 { return 8 }
    if derived(All()) != 15 { return 9 }
    if both_puts(All()) != 34 { return 10 }
    return 42
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
