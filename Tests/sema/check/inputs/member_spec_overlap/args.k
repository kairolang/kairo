// Corpus for sema/check/member_spec_overlap_files.k: fixes the method's
// arguments.
import lib::*

extend <T> G<T> {
    pub fn <> m<i32>(self) -> i32 { return 2 }
}
