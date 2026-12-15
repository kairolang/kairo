import named::{
    Named,
    tagged_size
}

/// Needs the conformance below.
pub eval fn <T> early() -> usize { return tagged_size<i64>() + sizeof(T) }

/// Names nothing.
pub eval fn <T> width() -> usize { return sizeof(T) }

extend i64 impl Named {
    /// The tag of i64.
    pub fn tag(const self) -> bool { return true }
}
