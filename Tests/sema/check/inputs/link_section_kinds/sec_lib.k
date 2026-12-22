// Imported by ../../link_section_kinds_imports.k.

@link_section(".lib_fn")
pub fn placed() -> i32 { return 1 }

@link_section(".lib_generic")
pub fn <T> placed_generic(v: T) -> T { return v }
