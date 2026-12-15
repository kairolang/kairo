// Corpus for sema/check/inherited_static_priv.k: a generic base with
// private and protected statics.
pub class <T> Slot {
    priv static hidden: i32 = 1
    priv static fn secret() -> i32 {
        return sizeof T as i32
    }

    prot static fn guarded() -> i32 {
        return sizeof T as i32
    }
}
