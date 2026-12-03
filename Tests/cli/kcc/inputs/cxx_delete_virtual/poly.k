// kcc_cxx_delete_virtual.k's module: Kairo classes with a virtual
// destructor that C++ news and deletes, and a counting global allocator
// that says which allocator served each block.
import builtin::base::alloc::*

static allocs: i32 = 0
static frees: i32 = 0
static last_size: usize = 0
static dtors: i32 = 0

pub class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 {
        allocs += 1
        last_size = size
        return System::alloc(size, align)
    }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) {
        frees += 1
        last_size = size
        System::free(ptr, size, align)
    }
    pub static fn resize(ptr: unsafe *u8, o: usize, nn: usize, align: usize) -> bool { return System::resize(ptr, o, nn, align) }
    pub static fn realloc(ptr: unsafe *u8, o: usize, nn: usize, align: usize) -> unsafe *u8 { return realloc_by_copy<Counting>(ptr, o, nn, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return System::alloc_zeroed(size, align) }
}

@set_global_allocator(Counting)

pub fn n_allocs() -> i32 { return allocs }
pub fn n_frees() -> i32 { return frees }
pub fn size_seen() -> usize { return last_size }
pub fn n_dtors() -> i32 { return dtors }

pub class Base {
    var tag: i32
    pub fn Base(self) { self.tag = 1 }
    @copy fn Base(self, const other: Self) = delete
    pub virtual fn op finally(self) { dtors += 1 }
}

pub class Derived derives Base {
    var a: i64
    var b: i64
    pub fn Derived(self) { self.a = 1; self.b = 2 }
    @copy fn Derived(self, const other: Self) = delete
    pub override fn op finally(self) { dtors += 10 }
}

// Virtual only through its base.
pub class Leaf derives Derived {
    var c: i64
    pub fn Leaf(self) { self.c = 3 }
    @copy fn Leaf(self, const other: Self) = delete
}

pub class <T> Holder derives Base {
    var v: T
    pub fn Holder(self, v: T) { self.v = v }
    @copy fn Holder(self, const other: Self) = delete
    pub fn get(const self) -> T { return self.v }
}

pub fn holder_get(h: *Holder<i64>) -> i64 { return h->get() }

// No virtual destructor: C++'s delete picks the class's operator at its
// own call, so the module's object needs none.
pub class Plain {
    var x: i32
    pub fn Plain(self) { self.x = 4 }
}

pub fn make_derived() -> *Base { return @create Derived() }

// C++'s own new-expression, in Kairo code: the class's operator new.
pub fn cxx_new_derived() -> unsafe *Derived { return @cxx::new Derived() }
