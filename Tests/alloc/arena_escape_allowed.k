// The forms SC368E leaves alone compile and run, and no block leaves the
// allocator that served it. From a scope: a plain result computed in it, a
// value built after it closes, an arena object built in it, a string built
// and dropped in it, a string literal, and a generic function returning its
// parameter. From an
// arena object: a field grown in its own methods, a value built in a method
// and stored to a field of `self`, a global-heap string handed to a method
// and kept in a field, a pointer to a field read and copied by the caller,
// a copy made by a static method and by a free function, and outside reads: a const call on a field, a copy of a field, an element
// read, and a field that owns no memory assigned to.
import builtin::base::alloc::*
import inputs::counting_arenas::*
import std::io::println

static stray: i32 = 0

class G {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { return System::alloc(size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        if aof(ptr) != 8 {
            stray += 1
            return
        }

        System::free(ptr, size, align)
    }

    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<G>(ptr, o, n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return System::alloc_zeroed(size, align) }
}

@set_global_allocator(G)

static buf:    [u8; 65536]
static bused:  usize = 0
static bmarks: i32   = 0
class Bump {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { var p = align_up(bused, align); bused = p + size; unsafe { return (&buf[0] as unsafe *u8) + p } }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return n <= o }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<Bump>(ptr, o, n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return Bump::alloc(size, align) }
    pub static fn enter() -> usize { bmarks += 1; return bused }
    pub static fn leave(m: usize) { bused = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { unsafe { return (&buf[0] as unsafe *u8, (&buf[0] as unsafe *u8) + 65536) } }
}

fn in_bump(p: unsafe *const u8) -> bool {
    var a  = p as usize
    var lo = unsafe (&buf[0] as unsafe *u8) as usize
    return a >= lo && a < lo + 65536
}

@set_scoped_allocator(Arenas)
class Log {
    pub var text:  string
    pub var items: [i32]
    pub var count: i32 = 0

    fn Log(self) {
        self.text.push_str("a log, long enough to leave the small buffer ..........")
    }

    fn add(self, n: i32) {
        self.items.push(n)
        var s = "built in the method and kept by the object ...........".copy()
        self.text = s
    }

    fn keep(self, s: string) {
        self.text = s
    }

    fn view(const self) -> *const string {
        return &self.text
    }

    fn size(const self) -> usize = self.items.size()

    static fn text_of(l: *const Log) -> string {
        return l->text.copy()
    }
}

fn text_of(l: *const Log) -> string {
    return l->text.copy()
}

@set_scoped_allocator(Bump)
fn literal() -> string {
    return "a literal is not allocated"
}

@set_scoped_allocator(Bump)
fn length() -> usize {
    var s = "built and dropped in the scope ......................".copy()
    s.push_str("!")
    return s.size()
}

fn built_after() -> string {
    var n: usize = 0
    @set_scoped_allocator(Bump) {
        var s = "measured in the scope ...............................".copy()
        n = s.size()
    }

    return f"{n} bytes"
}

@set_scoped_allocator(Bump)
fn make_log() -> Log {
    var l = Log()
    l.add(1)
    return l
}

@set_scoped_allocator(Bump)
fn <T> same(x: T) -> T {
    return x
}

fn main() -> i32 {
    check(length() == 54, "a plain result from the scope")
    var b = built_after()
    check(!in_bump(unsafe (b.data() as unsafe *const u8)), "a value built after the scope closed is not the scope's")
    check(b == "53 bytes", "the value built after the scope")
    check(same(7) == 7, "a generic function's parameter returned")
    var lit = literal()
    check(!in_bump(unsafe (lit.data() as unsafe *const u8)) && lit.size() == 26, "a literal returned from a scope")
    {
        var l = make_log()
        check(open_now() == 1, "an arena object built in a scope keeps its arena")
        l.add(2)
        var kept = "a global-heap string handed to the object ..............".copy()
        l.keep(kept)
        check(l.text.size() > 0, "the handed string is kept")
        l.add(3)
        var copied = l.text.copy()
        var viewed = l.view()->copy()
        check(copied == viewed, "a copy and a copy through the view agree")
        var by_static = Log::text_of(&l)
        var by_free   = text_of(&l)
        check(by_static == copied && by_free == copied, "copies made by a static method and a free function")
        check(aof(unsafe (by_static.data() as unsafe *const u8)) == 8, "a static method's copy is not in the arena")
        check(l.items.size() == 3 && l.size() == 3, "const calls from outside")
        check(l.items[0] == 1, "an element read from outside")
        l.count = 5
        check(l.count == 5, "a field that owns no memory, assigned from outside")
        copied.push_str("the caller's copy grows on the caller's heap ..............")
        check(aof(unsafe (copied.data() as unsafe *const u8)) == 8, "the copy is not in the arena")
    }

    check(opened == closed, "every arena closed once")
    check(freedn[0] == served[0], "every block the arena served went back to it")
    check(stray == 0, "no block of an arena reached the global allocator")
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: ok
