pub interface Named {
    fn tag(const self) -> bool
}

/// The size of a type that has a tag.
pub eval fn <T impl Named> tagged_size() -> usize { return sizeof(T) }
