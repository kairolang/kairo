// Corpus for sema/check/member_spec_overlap_files.k: fixes the class's
// arguments.
import lib::*

extend G<u8> {
    pub fn <U> m(self) -> i32 { return 3 }
}
