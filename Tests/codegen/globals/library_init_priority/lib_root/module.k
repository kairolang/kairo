// A stand-in for the toolchain's os library (main.k names it with
// --os-dir), so its TUs are library TUs.
module kairo::os

pub import self::count
pub import self::reader
pub import self::table
