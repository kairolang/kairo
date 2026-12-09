// Tests/codegen/sema_agreement/interface_pch_walk_outside.k: an interface
// and nothing else, so no object of its own; its file is no TU of the PCH.
pub interface Twice {
    fn twice(const self) -> i32
}
