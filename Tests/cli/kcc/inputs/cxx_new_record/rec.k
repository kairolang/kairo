// kcc_cxx_new_record.k's module: Kairo records Kairo code news and deletes
// with `@cxx::`, and a counting global allocator whose counts say which heap
// served each block.
ffi "c++" import "cbase.h"
import builtin::base::alloc::*
import generic

static allocs: i32 = 0
static frees: i32 = 0
static live: i64 = 0
static dtors: i32 = 0

pub class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        allocs += 1
        live += (size * 1000 + align) as i64
        return System::alloc(size, align)
    }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        frees += 1
        live -= (size * 1000 + align) as i64
        System::free(ptr, size, align)
    }
    pub static fn resize(ptr: unsafe *u8, o: usize, nn: usize, align: usize) -> bool { return System::resize(ptr, o, nn, align) }
    pub static fn realloc(ptr: unsafe *u8, o: usize, nn: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<Counting>(ptr, o, nn, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return System::alloc_zeroed(size, align) }
}

@set_global_allocator(Counting)

pub fn n_allocs() -> i32 { return allocs }
pub fn n_frees() -> i32 { return frees }
pub fn n_live() -> i64 { return live }
pub fn n_dtors() -> i32 { return dtors }

// Trivially destroyed: C++'s `new Plain[n]` still writes a cookie, for the
// size its `operator delete[]` takes.
pub class Plain {
    var x: i32
    pub fn Plain(self) { self.x = 4 }
    pub fn get(const self) -> i32 { return self.x }
}

pub class Tracked {
    var x: i64
    pub fn Tracked(self) { self.x = 5 }
    @copy fn Tracked(self, const other: Self) = delete
    fn op finally(self) { dtors += 1 }
}

pub struct Pair {
    var a: i64
    var b: i64
}

@align(64) pub struct Wide {
    var v: i32
}

pub enum Shape {
    Circle { r: i32 },
    Square { s: i32 },
}

pub class <T> Box {
    var v: T
    pub fn Box(self, v: T) { self.v = v }
    pub fn get(const self) -> T { return self.v }
}

// Its base is C++'s and has no virtual destructor.
pub class Based derives CBase {
    var q: i64
    pub fn Based(self) { self.q = 6 }
}

// The constructor is this file's alone: the expression reaches it.
pub class Hidden {
    var x: i32
    priv fn Hidden(self) { self.x = 7 }
    pub static fn one() -> unsafe *Hidden { return @cxx::new Hidden() }
    pub static fn many(n: usize) -> unsafe *Hidden { return @cxx::new [Hidden; n] }
    pub fn get(const self) -> i32 { return self.x }
}

pub class Outer {
    pub class Inner {
        var x: i32
        pub fn Inner(self) { self.x = 8 }
    }
}

pub fn new_plain() -> unsafe *Plain { return @cxx::new Plain() }
pub fn delete_plain(p: unsafe *Plain) { @cxx::delete p }
pub fn delete_const_plain(p: unsafe *const Plain) { @cxx::delete p }
pub fn new_plains(n: usize) -> unsafe *Plain { return @cxx::new [Plain; n] }
pub fn delete_plains(p: unsafe *Plain) { @cxx::delete [] p }
pub fn new_tracked(n: usize) -> unsafe *Tracked { return @cxx::new [Tracked; n] }
pub fn delete_tracked(p: unsafe *Tracked) { @cxx::delete [] p }
pub fn new_pair() -> unsafe *Pair { return @cxx::new Pair() }
pub fn delete_pair(p: unsafe *Pair) { @cxx::delete p }
pub fn new_wide() -> unsafe *Wide { return @cxx::new Wide() }
pub fn delete_wide(p: unsafe *Wide) { @cxx::delete p }
pub fn new_wides(n: usize) -> unsafe *Wide { return @cxx::new [Wide; n] }
pub fn delete_wides(p: unsafe *Wide) { @cxx::delete [] p }
pub fn circle(r: i32) -> Shape { return Shape::Circle { r: r } }
pub fn delete_shape(p: unsafe *Shape) { @cxx::delete p }
pub fn new_box() -> unsafe *Box<i64> { return @cxx::new Box<i64>(9) }
pub fn delete_box(p: unsafe *Box<i64>) { @cxx::delete p }
pub fn new_based() -> unsafe *Based { return @cxx::new Based() }
pub fn delete_based(p: unsafe *Based) { @cxx::delete p }
pub fn new_inner() -> unsafe *Outer::Inner { return @cxx::new Outer::Inner() }
pub fn delete_inner(p: unsafe *Outer::Inner) { generic::delete_one(p) }

pub fn generic_plain() -> unsafe *Plain { return generic::new_one<Plain>() }
pub fn generic_plains(n: usize) -> unsafe *Plain { return generic::new_many<Plain>(n) }
pub fn generic_delete_plain(p: unsafe *Plain) { generic::delete_one(p) }
pub fn generic_delete_plains(p: unsafe *Plain) { generic::delete_many(p) }
pub fn generic_delete_box(p: unsafe *Box<i64>) { generic::delete_one(p) }

pub fn new_gadget() -> unsafe *Gadget { return @cxx::new Gadget(2) }
pub fn delete_gadget(p: unsafe *Gadget) { @cxx::delete p }
pub fn generic_gadgets(n: usize) -> unsafe *Gadget { return generic::new_many<Gadget>(n) }
pub fn generic_delete_gadget(p: unsafe *Gadget) { generic::delete_one(p) }
