/// --- The Kairo Project ----------------- Lib/sys/standin/calendar.k --- ///
///
///   The calendar of a target with no operating system: a date and time of
///   day as nanoseconds since 1970-01-01 UTC, and back. The file systems and
///   the wall clock (clock.k) convert here and nowhere else, so a date one
///   of them wrote is the date the others read.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__UEFI__) {
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec
}

/// A date and a time of day, as a clock or a file system states them
pub struct Civil {
    /// The year, with its century
    pub var year: u32 = 0
    /// 1 to 12
    pub var month: u32 = 0
    /// 1 to 31
    pub var day: u32 = 0
    /// 0 to 23
    pub var hour: u32 = 0
    /// 0 to 59
    pub var minute: u32 = 0
    /// 0 to 59
    pub var second: u32 = 0
    /// The nanoseconds past the second
    pub var nano: u32 = 0
    /// How many minutes east of UTC the time is; null when nothing says
    pub var zone: i32? = null
}

/// Whether a zone `east` minutes east of UTC can be: at most a day either way
pub fn is_zone(east: i32) -> bool {
    return east >= -1440 && east <= 1440
}

// The arithmetic is in 32 bits wherever the years of a 64-bit nanosecond
// count (1677 to 2262) let it be: a 32-bit target divides 64 bits by a call

// Howard Hinnant's days_from_civil: days from 1970-01-01 to the date
// (howardhinnant.github.io/date_algorithms.html), for a year after 0
priv fn days_from_civil(year: u32, month: u32, day: u32) -> i32 {
    const y   = if month <= 2 => year - 1 else => year
    const era = y / 400
    const yoe = y - era * 400
    const doy = (153 * (if month > 2 => month - 3 else => month + 9) + 2) / 5 + day - 1
    const doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return (era * 146097 + doe) as i32 - 719468
}

/// `c` as nanoseconds since 1970-01-01 UTC. A date that states no zone is
/// `zone` minutes east of UTC. Null when a field is out of its range: a
/// time never written, or a clock that is not there. The years are those
/// whose nanoseconds fit in 64 bits
pub fn civil_ns(const c: Civil, zone: i32) -> i64? {
    const east = c.zone ?? zone
    if c.year < 1678
        || c.year > 2261
        || c.month < 1
        || c.month > 12
        || c.day < 1
        || c.hour > 23
        || c.minute > 59
        || c.second > 59
        || c.nano > 999999999
        || !is_zone(east) {
        return null
    }

    const first = days_from_civil(c.year, c.month, 1)
    if first + c.day as i32 > days_from_civil(
        c.year + c.month / 12,
        c.month % 12 + 1,
        1,
    ) {
        return null
    }

    const day = first + c.day as i32 - 1
    const sec = (c.hour * 3600 + c.minute * 60 + c.second) as i32 - east * 60
    return (day as i64 * 86400 + sec as i64) * 1000000000 + c.nano as i64
}

/// The date and time `ns` nanoseconds after 1970-01-01 UTC at `zone`
/// minutes east of UTC. The zone is not stated in `c`
pub fn civil_of(ns: i64, zone: i32, @inout c: Civil) {
    var s = ns / 1000000000
    var n = (ns - s * 1000000000) as i32
    if n < 0 {
        n += 1000000000
        s -= 1
    }

    // in seconds, where no zone can overflow
    s += zone * 60
    var days = (s / 86400) as i32
    var left = (s - days as i64 * 86400) as i32
    if left < 0 {
        left += 86400
        days -= 1
    }

    // from a year at most four too early: 366 days a year and two years off
    c.year = (1970 + days / 366 - 2) as u32
    while days >= days_from_civil(c.year + 1, 1, 1) {
        ++c.year
    }

    c.month = 1
    while c.month < 12 && days >= days_from_civil(c.year, c.month + 1, 1) {
        ++c.month
    }

    const sec = left as u32
    c.day    = (days - days_from_civil(c.year, c.month, 1) + 1) as u32
    c.hour   = sec / 3600
    c.minute = (sec / 60) % 60
    c.second = sec % 60
    c.nano   = n as u32
}

eval if defined!(__UEFI__) {
    /// An EFI_TIME's fields. Its TimeZone counts the other way round: UTC
    /// is the local time plus TimeZone minutes
    pub fn civil_of_efi(t: efi_base::EFI_TIME, @inout c: Civil) {
        c.year   = t.Year
        c.month  = t.Month
        c.day    = t.Day
        c.hour   = t.Hour
        c.minute = t.Minute
        c.second = t.Second
        c.nano   = t.Nanosecond
        if (t.TimeZone as i32) != efi_spec::EFI_UNSPECIFIED_TIMEZONE {
            c.zone = -(t.TimeZone as i32)
        }
    }
}
