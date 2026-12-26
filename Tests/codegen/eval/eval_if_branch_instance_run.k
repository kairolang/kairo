// What a branch of an `eval if` calls is checked only for the instances that
// take the branch, whatever the condition asks: a type query, a size, a value
// parameter, an `eval fn`, one inside another. A recursion ends where its
// condition does. An instance over a fixed array runs too where the hole, the
// division or the method that does not fit it is never run: another condition
// keeps it out, the body is an explicit specialization's, nothing calls it, or
// the code before it leaves the function.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=error
// RUN: %t.exe

ffi "c++" import "cstdlib"
ffi "c++" import "stdexcept"
ffi "c++" import "string"

struct Zst { }

enum Color {
    Red,
    Green,
}

fn <T> show(const x: T) -> string {
    return f"{x}"
}

fn <T> per(n: usize) -> usize {
    return n / sizeof T
}

eval fn <T> is_wide() -> bool {
    return sizeof T == 16
}

fn <T> kind(const x: T) -> string {
    eval if __builtin_is_nullable<T>() {
        return "nullable"
    } else if __builtin_is_enum<T>() {
        return "enum " + show(x)
    } else if __builtin_is_floating_point<T>() {
        return "float " + show(x)
    } else if __builtin_is_unsigned<T>() {
        return "unsigned " + show(x)
    } else if __builtin_is_integral<T>() {
        return "integer " + show(x)
    } else {
        return "other " + show(x)
    }
}

fn <T> by_eval_fn(const x: T) -> string {
    eval if is_wide<T>() {
        return "wide"
    } else {
        return show(x)
    }
}

fn <T> by_size(const x: T) -> string {
    eval if sizeof T > 8 {
        return "wide"
    } else {
        return show(x)
    }
}

fn <T> count(n: usize) -> usize {
    eval if sizeof T == 0 {
        return n
    } else {
        return per<T>(n)
    }
}

fn <eval N: usize> three() -> i32 {
    var a: [i32; N] = [1, 2, 3]
    return a[2]
}

fn <eval N: usize> list() -> i32 {
    eval if N == 3 {
        return three<N>()
    } else {
        return 0
    }
}

fn <eval N: usize> sum() -> usize {
    eval if N == 0 {
        return 0
    } else {
        return N + sum<N - 1>()
    }
}

/// The element types a branch formats by address have no formatter needed.
fn <T> by_address(const x: T) -> string {
    eval if __builtin_is_array<T>() || __builtin_is_union<T>() || __builtin_is_pointer<T>() {
        return f"{&x}"
    } else {
        return f"{x}"
    }
}

fn <T> addressed(const x: T) -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else {
        return f"{&x}"
    }
}

fn <T> same(p: *T) -> string {
    eval if __builtin_is_same<T, [u8; 2]>() {
        return "plain " + show(*p)
    } else {
        return "other"
    }
}

fn <T> outer(const x: T) -> string {
    return show(x)
}

fn <> outer<[u8; 2]>(const x: [u8; 2]) -> string {
    return "two bytes"
}

fn <T> specialized(const x: T) -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else {
        return outer(x)
    }
}

fn <T> returns_first(const x: T) -> string {
    eval if sizeof T == 2 {
        return "two bytes"
    }

    return show(x)
}

fn <T> returns_first_at_run_time(const x: T) -> string {
    if sizeof T == 2 {
        return "two bytes"
    }

    return show(x)
}

fn <T> each(const xs: [T]) -> string {
    var out = "["
    for const *x in xs {
        out += show(*x)
    }

    return out + "]"
}

fn <T> behind(const x: T) -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else {
        const none: [T] = []
        return returns_first(x) + ", " + returns_first_at_run_time(x) + ", " + each(
            none,
        )
    }
}

class <T> Cell {
    var v: *const T
    fn Cell(self, v: *const T) {
        self.v = v
    }

    fn text(const self) -> string {
        eval if __builtin_is_union<T>() {
            return "union"
        } else {
            return show(*self.v)
        }
    }

    fn whole(const self) -> string requires sizeof T != 2 {
        return f"{*self.v}"
    }

    fn size(const self) -> usize {
        return sizeof T
    }
}

fn <T> cell_size(const x: T) -> usize {
    eval if __builtin_is_union<T>() {
        return 0
    } else {
        return Cell(&x).size()
    }
}

fn <T, U> guarded(n: usize) -> usize {
    eval if __builtin_is_union<T>() {
        return 0
    } else {
        if sizeof U == 0 {
            return n
        }

        return per<U>(n)
    }
}

fn <T> closure_not_called(const x: *const T, n: usize) -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else {
        var text = fn (p: *const T) -> string {
            return show(*p)
        }

        if n > 100 {
            return text(x)
        }

        return "short"
    }
}

fn or_else(ok: bool, f: fn() -> string) -> string {
    return if ok => "ok" else => f()
}

fn <T> closure_as_fallback(const x: *const T) -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else {
        return or_else(
            true,
            fn () |x| -> string {
                return show(*x)
            },
        )
    }
}

fn <T> need_text() panic {
    if sizeof T == 2 {
        panic ("no text")
    }
}

fn <T> after_panic(const x: T) panic -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else {
        need_text<T>()
        return show(x)
    }
}

class Gate {
    var n: usize
    fn Gate(self, n: usize) {
        self.n = n
    }

    fn op + (const self, other: usize) panic -> usize {
        if other == 2 {
            panic ("two")
        }

        return self.n + other
    }
}

fn <T> after_panic_operator(const x: T) panic -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else {
        const g = Gate(1)
        const n = g + sizeof T
        return show(x)
    }
}

fn <T> texts(const x: *const T) -> yield string {
    eval if __builtin_is_union<T>() {
        yield "union"
    } else {
        var s = show(*x)
        yield s
    }
}

@unwind
fn <T> after_exception(const x: T) -> string {
    eval if __builtin_is_union<T>() {
        return "union"
    } else {
        cxx::std::stoi(cxx::std::string("x"))
        return show(x)
    }
}

fn stop_here() -> ! {
    cxx::std::exit(0)
}

fn <T> after_stop(const x: T) -> i32 {
    eval if __builtin_is_union<T>() {
        return 15
    } else {
        stop_here()
        return show(x).size() as i32 + 15
    }
}

fn main() -> i32 {
    const w: [i64; 2] = [1, 2]
    const n: i32?     = 3
    if kind(n) != "nullable" || kind(Color::Green) != "enum Color::Green" {
        return 1
    }

    if kind(1.5) != "float 1.5" || kind(7 as u32) != "unsigned 7" || kind(-7) != "integer -7" {
        return 2
    }

    if kind("s") != "other s" || by_eval_fn(w) != "wide" || by_eval_fn(5) != "5" {
        return 3
    }

    if by_size(w) != "wide" || by_size(5) != "5" {
        return 4
    }

    if count<Zst>(8) != 8 || count<u32>(8) != 2 {
        return 5
    }

    if list<3>() != 3 || list<4>() != 0 || sum<5>() != 15 {
        return 6
    }

    const a: [u8; 2]  = [65, 66]
    const b: [i32; 2] = [1, 2]
    if by_address(4) != "4" || addressed(a) == "union" || addressed(b) == "union" {
        return 7
    }

    if same<const [u8; 2]>(&a) != "other" || specialized(a) != "two bytes" {
        return 8
    }

    if behind(a) != "two bytes, two bytes, []" {
        return 9
    }

    if cell_size(a) != 2 || guarded<[u8; 2], Zst>(8) != 8 || guarded<[u8; 2], u32>(8) != 2 {
        return 10
    }

    if closure_not_called(&a, 1) != "short" || closure_as_fallback(&a) != "ok" {
        return 11
    }

    var panics = 0
    try {
        after_panic(a)
    } catch {
        panics += 1
    }

    try {
        after_panic_operator(a)
    } catch {
        panics += 1
    }

    if panics != 2 {
        return 12
    }

    var made   = texts(&a)
    var thrown = false
    try {
        after_exception(a)
    } catch e: cxx::std::exception {
        thrown = true
    }

    if !thrown {
        return 13
    }

    // ends the program with 0
    return after_stop(a)
}
