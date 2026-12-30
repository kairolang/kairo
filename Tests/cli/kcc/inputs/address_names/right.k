import left::{
    Box,
    Plain,
}

pub fn two() -> Box<Plain> {
    return Box<Plain>(Plain())
}

pub fn boxes() -> [Box<Plain>] {
    return [Box<Plain>(Plain())]
}

pub fn plains() -> [Plain] {
    return [Plain()]
}
