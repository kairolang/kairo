// Corpus for codegen/oop/inherited_static_cross_module.k: a generic base
// whose static members a subclass in another module uses.
pub class <T> Slot {
    prot static used: i32 = 2
    prot static fn size() -> i32 {
        return sizeof T as i32
    }

    pub static fn twice() -> i32 {
        return 2 * (sizeof T as i32)
    }
}
