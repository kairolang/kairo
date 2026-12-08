// A small os library for the sys generator's fixtures: a few functions, constants and types
// per family, declared the way the real families declare them. Nothing here runs.

module kairo::os

pub import self::linux
pub import self::posix
pub import self::windows
pub import self::uefi
