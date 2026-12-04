// Imported by Tests/codegen/sema_agreement/macro_sibling_import.k.
macro over!(n) {
    pub fn n(x: bool) -> i32 { return 1 }
    pub fn n(x: i32) -> i32 { return 2 }
    pub fn n(x: string) -> i32 { return 3 }
}

over!(pick)
