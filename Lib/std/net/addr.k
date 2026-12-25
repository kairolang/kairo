/// --- The Kairo Project --------------------------- Lib/std/net/addr.k --- ///
///
///   The `std::net::addr` module: the address API for IP addresses and ports.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

// The addresses are sys::net's own: `SocketAddr`, `Ipv4` and `Ipv6` are plain
//
// `OsAddr` is deliberately NOT re-exported. It is the kernel's record, 132
// bytes of sockaddr storage, and the only layer that should name it is the one
// that hands it to the OS. An application says `SocketAddr`; socket.k converts
// at the boundary.


pub import sys::net::Ipv4
pub import sys::net::Ipv6
pub import sys::net::SocketAddr

extend Ipv4 {
    /// `127.0.0.1`, the address a host reaches itself on.
    pub static fn localhost() -> Ipv4 {
        return Ipv4 { bits: 0x7F000001 }
    }

    /// `0.0.0.0`: every address the host has, for a listener that should answer on all of them
    /// answer on all of them.
    pub static fn unspecified() -> Ipv4 {
        return Ipv4 { bits: 0 }
    }

    /// Whether the address is `127.0.0.0/8`, which never leaves the host.
    pub fn is_loopback(const self) -> bool {
        return (self.bits >> 24) == 127
    }

    /// Whether the address is `0.0.0.0`.
    pub fn is_unspecified(const self) -> bool {
        return self.bits == 0
    }

    /// Whether the address is private (RFC 1918): `10/8`, `172.16/12` or
    /// `192.168/16`.
    pub fn is_private(const self) -> bool {
        const a = (self.bits >> 24) as u8
        const b = ((self.bits >> 16) & 0xFF) as u8
        if a == 10 {
            return true
        }

        if a == 172 && b >= 16 && b <= 31 {
            return true
        }

        return a == 192 && b == 168
    }
}

extend Ipv6 {
    /// `::1`, the address a host reaches itself on.
    pub static fn localhost() -> Ipv6 {
        return Ipv6 { hi: 0, lo: 1 }
    }

    /// `::`: every address the host has.
    pub static fn unspecified() -> Ipv6 {
        return Ipv6 { hi: 0, lo: 0 }
    }

    /// Whether the address is `::1`.
    pub fn is_loopback(const self) -> bool {
        return self.hi == 0 && self.lo == 1
    }

    /// Whether the address is `::`.
    pub fn is_unspecified(const self) -> bool {
        return self.hi == 0 && self.lo == 0
    }
}

extend SocketAddr {
    /// `127.0.0.1:port`.
    pub static fn loopback_v4(port: u16) -> SocketAddr {
        return SocketAddr::V4 { ip: Ipv4::localhost(), port: port }
    }

    /// `0.0.0.0:port`, for a listener on every address the host has. Port 0
    /// asks the OS to choose; `local_addr` then reports what it chose.
    pub static fn any_v4(port: u16) -> SocketAddr {
        return SocketAddr::V4 { ip: Ipv4::unspecified(), port: port }
    }

    /// `[::1]:port`.
    pub static fn loopback_v6(port: u16) -> SocketAddr {
        return SocketAddr::V6 { ip: Ipv6::localhost(), port: port, flow: 0, scope: 0 }
    }

    /// `[::]:port`, for a listener on every address the host has.
    pub static fn any_v6(port: u16) -> SocketAddr {
        return SocketAddr::V6 { ip: Ipv6::unspecified(), port: port, flow: 0, scope: 0 }
    }

    /// Whether the address is this host's own.
    pub fn is_loopback(const self) -> bool {
        match self {
            case .V4(const ip, const port) {
                return ip.is_loopback()
            } case .V6(const ip, const port, const flow, const scope) {
                return ip.is_loopback()
            }
        }
    }

    /// Whether the address names every address the host has.
    pub fn is_unspecified(const self) -> bool {
        match self {
            case .V4(const ip, const port) {
                return ip.is_unspecified()
            } case .V6(const ip, const port, const flow, const scope) {
                return ip.is_unspecified()
            }
        }
    }

    /// Whether the address is IPv4.
    pub fn is_v4(const self) -> bool {
        match self {
            case .V4(const ip, const port) {
                return true
            } default {
                return false
            }
        }
    }
}
