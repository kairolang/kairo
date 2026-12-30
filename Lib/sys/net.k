/// --- The Kairo Project -------------------------------- Lib/sys/net.k --- ///
///
///   sys::net: sockets (TCP, UDP and Unix), their addresses, and name
///   lookup. A socket is a `Socket`, which closes on drop; the calls take
///   its `RawHandle`, as sys's file calls do. An address in the OS's own
///   form is an `OsAddr`: every call that takes or fills an address takes
///   one, so nothing converts twice and a Unix name keeps the length the
///   kernel gave it. `SocketAddr` is the portable IP form.
///
///   Every socket sys makes is not inherited by a program the process
///   starts, is opened overlapped on Windows (so `sys::poll` can take it),
///   and never raises SIGPIPE: a send to a peer that is gone raises
///   `IoError` with kind `BrokenPipe`.
///
///   Exists on the hosted tiers, on WASI preview 2 (wasm32-wasip2), whose sockets
///   are wasi:sockets through wasi-libc, and on UEFI, where the sockets are the
///   firmware's TCP4, TCP6, UDP4 and UDP6 protocols and a lookup asks its DNS4
///   and DNS6 services (standin/netefi.k); a firmware with no network stack
///   raises `Unsupported` where the stack is first needed. UEFI and wasip2 have
///   no Unix sockets. The poll side of sockets (accept, connect, send, recv as
///   completions) is in `sys::poll`.
///
///   Address parsing follows Rust's core::net::parser and its IPv6
///   formatting (RFC 5952), both under the MIT or Apache-2.0 license.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::error::*
import module::handle::RawHandle
import module::os_str::*

// WASI preview 2: wasi-libc's POSIX socket calls over wasi:sockets, under
// the names the hosted code below uses
eval if defined!(__wasip2__) {
    import os::wasi::errno_values as posix_errno
    import os::wasi::libc as posix_libc
    import os::wasi::misc as bsd_socket
    import os::wasi::misc as posix_fcntl
    import os::wasi::misc as posix_in
    import os::wasi::misc as posix_misc
    import os::wasi::misc as posix_socket
    import os::wasi::types as posix_types
    import module::time
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::in_h as posix_in
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::socket as posix_socket
    import os::posix::types as posix_types
}

eval if defined!(__linux__) {
    import os::linux::socket as linux_socket
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
} else if defined!(__APPLE__) {
    import os::darwin::socket as bsd_socket
} else if defined!(__FreeBSD__) {
    import os::freebsd::socket as bsd_socket
} else if defined!(__NetBSD__) {
    import os::netbsd::socket as bsd_socket
} else if backend!(uefi) {
    import os::uefi::uefibasetype as efi_base
    import module::standin::netefi
    import module::standin::sock
} else if defined!(_WIN32) {
    import builtin::ctypes::c_char
    import os::windows::misc as win_misc
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as winbase
    import os::windows::winerror_misc as wsaerror
    import os::windows::winsock2 as winsock
}

/// Whether the tier's sockets have a Unix family. Not on WASI preview 2
/// (wasi:sockets) nor UEFI (its TCP and UDP protocols): there no `Unix`
/// family exists, and naming it, or anything that makes a Unix address, is
/// a compile error. The one condition every Unix-only path is gated on.
eval if backend!(wasip2, uefi) {
    /// False on this tier: its sockets have no Unix family.
    pub eval UNIX_SOCKETS: bool = false
} else {
    /// True: this tier's sockets have a Unix family.
    pub eval UNIX_SOCKETS: bool = true
}

eval if backend!(wasip2) {
    /// What a socket speaks: IPv4 or IPv6. wasi:sockets has no Unix family
    /// (`UNIX_SOCKETS`): naming `Unix` is a compile error.
    pub enum Family derives u8 {
        /// An IPv4 address and port.
        V4,
        /// An IPv6 address and port.
        V6,
        /// A Unix socket, named by a path.
        @unavailable("wasi:sockets has no Unix family: its sockets are TCP and UDP over IPv4 and IPv6")
        Unix,
    }
} else if backend!(uefi) {
    /// What a socket speaks: IPv4 or IPv6. The firmware's TCP and UDP
    /// protocols have no Unix family (`UNIX_SOCKETS`): naming `Unix` is a
    /// compile error.
    pub enum Family derives u8 {
        /// An IPv4 address and port.
        V4,
        /// An IPv6 address and port.
        V6,
        /// A Unix socket, named by a path.
        @unavailable("the firmware's TCP and UDP protocols have no Unix family: UEFI sockets are IPv4 and IPv6 only")
        Unix,
    }
} else {
    /// What a socket speaks: IPv4, IPv6 or a Unix socket's names.
    pub enum Family derives u8 {
        /// An IPv4 address and port.
        V4,
        /// An IPv6 address and port.
        V6,
        /// A Unix socket, named by a path.
        Unix,
    }
}

/// A byte stream (TCP, or a stream Unix socket) or datagrams (UDP).
pub enum Kind derives u8 {
    /// A byte stream with no message boundaries.
    Stream,
    /// Separate messages, each sent and received whole.
    Datagram,
}

/// Which direction `shutdown` ends.
pub enum Shutdown derives u8 {
    /// End the receiving side.
    Read,
    /// End the sending side; the peer then reads the end of the stream.
    Write,
    /// End both sides.
    Both,
}

/// An IPv4 address. `bits` holds a.b.c.d as a << 24 | b << 16 | c << 8 | d.
pub struct Ipv4 {
    /// The address as a 32-bit number, first byte in the top bits.
    pub var bits: u32
}

/// An IPv6 address: `hi` the first eight bytes, `lo` the last eight, the
/// first byte at the top of each.
pub struct Ipv6 {
    /// The first 8 bytes of the address, first byte at the top.
    pub var hi: u64
    /// The last 8 bytes of the address, last byte at the bottom.
    pub var lo: u64
}

/// An IP address and port. Plain data: 32 bytes, copied freely. A Unix
/// socket's name has no `SocketAddr`; it lives in an `OsAddr`.
pub enum SocketAddr {
    /// An IPv4 address and port.
    V4 { ip: Ipv4, port: u16 },
    /// `flow` is the flow label, `scope` the interface a link-local
    /// address belongs to (0: none).
    V6 { ip: Ipv6, port: u16, flow: u32, scope: u32 },
}

/// An address in the OS's own form: the `sockaddr` bytes and their length.
/// 132 bytes, more than IDIOMS' 8, because it is the kernel's record: the
/// size of `sockaddr_storage` on every target.
pub struct OsAddr {
    priv var _store: [u8; 128]
    priv var _len:   u32       = 0
}

/// An open socket. Moves, never copies; dropping it closes the socket and
/// ignores what the OS says, so a caller that needs the answer calls
/// `close`. Its own class and not a `Handle`: Windows closes a socket with
/// `closesocket`, not `CloseHandle`.
pub class Socket {
    priv var _raw: RawHandle
    //@ raw linux, posix, wasip2: i32 = Socket::release(self).value as i32 <- unsafe Socket::adopt(RawHandle { value: r as isize })
    //@ raw linux: isize = Socket::release(self).value <- unsafe Socket::adopt(RawHandle { value: r })
    //@ raw windows: SOCKET = Socket::release(self).value as SOCKET <- unsafe Socket::adopt(RawHandle { value: r as isize })

    priv inline fn Socket(self, raw: RawHandle) {
        self._raw = raw
        // a descriptor number is reused: a new socket starts with no limits
        eval if backend!(wasip2) {
            forget_limits(raw)
        }
    }

    /// Takes the socket from `other`, which is left empty.
    @move
    pub inline fn Socket(self, other: Self) {
        self._raw  = other._raw
        other._raw = RawHandle { value: -1 }
    }

    /// Closes the socket, ignoring what the OS says.
    pub inline fn op finally(self) {
        if self._raw.value != -1 {
            try {
                close_raw(self._raw)
            } catch { }
        }
    }

    /// Takes ownership of `raw`. Unsafe: `raw` must be an open socket owned
    /// by nothing else.
    pub static inline fn adopt(raw: RawHandle) unsafe -> Socket {
        return Socket(raw)
    }

    /// The socket's number, still owned by this `Socket`.
    pub inline fn raw(const self) -> RawHandle {
        return self._raw
    }

    /// Gives up ownership without closing.
    pub static inline fn release(@move s: Socket) -> RawHandle {
        const r = s._raw
        s._raw = RawHandle { value: -1 }
        return r
    }
}

// --- sockets ------------------------------------------------------------------

/// Closes `s` and reports what the OS said. The socket is gone either way.
//@ posix, wasip2: close(s)
//@ windows: closesocket(s)
//@ uefi: hand
pub fn close(@move s: Socket) panic(NetError!)

/// Closes the socket `r` names, for an owner that holds a `RawHandle`.
//@ posix, wasip2: close(s)
//@ windows: closesocket(s)
//@ notrap
//@ uefi: hand
prot fn close_raw(s: RawHandle) panic(NetError!)

/// A new socket of `family` and `kind`, not inherited by a program the
/// process starts. On macOS it is also set not to raise SIGPIPE.
//@ linux, freebsd, netbsd: socket(family_code(family), kind_code(kind) | SOCK_CLOEXEC, 0)
//@ darwin:  hand
//@ windows: WSASocketW(family_code(family), kind_code(kind), 0, null, 0, WSA_FLAG_OVERLAPPED | WSA_FLAG_NO_HANDLE_INHERIT)
//@ wasip2:  socket(family_code(family), kind_code(kind), 0)
//@ uefi: hand
pub fn open(family: Family, kind: Kind) panic(NetError!) -> Socket

/// Gives `s` the local address `addr`.
//@ posix, windows, wasip2: bind(s, addr.os_ptr(), addr.os_size())
//@ posix: on EBADF => check cold::deny_search(s.value as i32)
//@ uefi: hand
pub fn bind(s: RawHandle, const addr: OsAddr) panic(NetError!)

/// Makes `s` accept connections, with room for `backlog` that are not
/// accepted yet (the OS may cap it).
//@ posix, windows, wasip2: listen(s, backlog)
//@ posix: on EBADF => check cold::deny_search(s.value as i32)
//@ uefi: hand
pub fn listen(s: RawHandle, backlog: i32) panic(NetError!)

/// Connects `s` to `addr` and waits until it is connected or refused. A
/// signal does not cut it short; a write timeout that runs out raises
/// `TimedOut`. On a non-blocking socket a connect that has to wait raises
/// (`IoError` with EINPROGRESS or WSAEWOULDBLOCK): use `sys::poll`'s
/// `submit_connect` there.
//@ posix, wasip2: hand
//@ windows: connect(s, addr.os_ptr(), addr.os_size())
//@ uefi: hand
pub fn connect(s: RawHandle, const addr: OsAddr) panic(NetError!)

/// Takes the next connection waiting on the listening socket `s`. The new
/// socket is blocking and not inherited; `peer` gets the other end's
/// address.
//@ linux, freebsd, netbsd: accept4(s, peer.os_space(), peer.os_len(), SOCK_CLOEXEC)
//@ wasip2:  accept4(s, peer.os_space(), peer.os_len(), 0)
//@ darwin, windows: hand
//@ linux, freebsd, netbsd, wasip2: on EAGAIN | EWOULDBLOCK => ran_out_accept(s, code)
//@ posix: on EBADF => check cold::deny_search(s.value as i32)
//@ uefi: hand
pub fn accept(s: RawHandle, @inout peer: OsAddr) panic(NetError!) -> Socket

/// Ends one direction of `s`, or both. The other end reads 0 after a
/// `Shutdown::Write`.
//@ posix, windows, wasip2: shutdown(s, shutdown_code(how))
//@ posix: on EBADF => check cold::deny_search(s.value as i32)
//@ uefi: hand
pub fn shutdown(s: RawHandle, how: Shutdown) panic(NetError!)

/// Sends what `s` takes now of `bytes` and returns how many; a stream may
/// take fewer. Never raises SIGPIPE.
//@ posix:   sendto(s, bytes, MSG_NOSIGNAL, null, 0)
//@ windows: send(s, bytes, 0)
//@ wasip2:  hand
//@ posix:   on EAGAIN | EWOULDBLOCK => ran_out(s, code)
//@ posix: on EBADF => check cold::deny_search(s.value as i32)
//@ uefi: hand
pub inline fn send(s: RawHandle, bytes: [const u8;]) panic(NetError!) -> usize

/// Receives up to `buf.size()` bytes; 0 when the peer has shut down its
/// sending side (or sent an empty datagram).
//@ posix:   recvfrom(s, buf, 0, null, null)
//@ windows, wasip2: hand
//@ posix:   on EAGAIN | EWOULDBLOCK => ran_out(s, code)
//@ posix: on EBADF => check cold::deny_search(s.value as i32)
//@ uefi: hand
pub inline fn recv(s: RawHandle, @inout buf: [u8;]) panic(NetError!) -> usize

/// Sends one datagram of `bytes` to `to`.
//@ posix:   sendto(s, bytes, MSG_NOSIGNAL, to.os_ptr(), to.os_size())
//@ windows: sendto(s, bytes, 0, to.os_ptr(), to.os_size())
//@ wasip2:  hand
//@ posix:   on EAGAIN | EWOULDBLOCK => ran_out(s, code)
//@ posix: on EBADF => check cold::deny_search(s.value as i32)
//@ uefi: hand
pub inline fn send_to(s: RawHandle, bytes: [const u8;], const to: OsAddr) panic(NetError!) -> usize

/// Receives one datagram into `buf` and returns its size (cut to
/// `buf.size()`); `from` gets the sender's address.
//@ posix:   recvfrom(s, buf, 0, from.os_space(), from.os_len())
//@ windows, wasip2: hand
//@ posix:   on EAGAIN | EWOULDBLOCK => ran_out(s, code)
//@ posix: on EBADF => check cold::deny_search(s.value as i32)
//@ uefi: hand
pub inline fn recv_from(s: RawHandle, @inout buf: [u8;], @inout from: OsAddr) panic(NetError!) -> usize

/// The address `s` is bound to.
//@ posix, windows, wasip2: getsockname(s, addr.os_space(), addr.os_len())
//@ posix: on EBADF => check cold::deny_search(s.value as i32)
//@ uefi: hand
pub fn local_addr(s: RawHandle, @inout addr: OsAddr) panic(NetError!)

/// The address of the other end of the connected socket `s`.
//@ posix, windows, wasip2: getpeername(s, addr.os_space(), addr.os_len())
//@ posix: on EBADF => check cold::deny_search(s.value as i32)
//@ uefi: hand
pub fn peer_addr(s: RawHandle, @inout addr: OsAddr) panic(NetError!)

// --- options ----------------------------------------------------------------

/// Sends small writes at once instead of gathering them (TCP_NODELAY).
//@ posix, windows, uefi: hand
//@ wasip2:  unavailable "wasi:sockets has no TCP_NODELAY: the host decides when a stream's bytes go"
pub fn set_nodelay(s: RawHandle, on: bool) panic(NetError!)

/// Whether small writes go at once (TCP_NODELAY).
//@ posix, windows, uefi: hand
//@ wasip2:  unavailable "wasi:sockets has no TCP_NODELAY: the host decides when a stream's bytes go"
pub fn nodelay(s: RawHandle) panic(NetError!) -> bool

/// Lets `bind` take a local address that a closed connection still holds
/// (SO_REUSEADDR). Does nothing on Windows: there SO_REUSEADDR lets another
/// socket take a port in use, and binding after a close already works. Does
/// nothing on WASI preview 2 either, where wasi:sockets always binds so.
//@ posix:   hand
//@ windows, wasip2: nop
//@ uefi: hand
pub fn set_reuse_address(s: RawHandle, on: bool) panic(NetError!)

/// Makes calls on `s` return at once instead of waiting.
//@ posix, wasip2: hand
//@ windows: ioctlsocket(s, FIONBIO as i32, out v = on as u32)
//@ uefi: hand
pub fn set_nonblocking(s: RawHandle, on: bool) panic(NetError!)

/// How long a receive may wait, in nanoseconds (rounded up to what the OS
/// counts in); null or 0: no limit. A receive on a blocking socket that
/// waits that long raises `TimedOut` on every target.
//@ posix, windows, wasip2, uefi: hand
pub fn set_read_timeout(s: RawHandle, ns: u64?) panic(NetError!)

/// How long a send may wait; as `set_read_timeout`.
//@ posix, windows, wasip2, uefi: hand
pub fn set_write_timeout(s: RawHandle, ns: u64?) panic(NetError!)

/// What `close` does with data not yet sent: with `seconds`, wait up to
/// that long for it to go (0: drop it and reset the connection); null: the
/// default, close at once and send it in the background.
//@ posix, windows, uefi: hand
//@ wasip2:  unavailable "wasi:sockets has no SO_LINGER: a close always sends the rest in the background"
pub fn set_linger(s: RawHandle, seconds: u32?) panic(NetError!)

// --- name lookup ------------------------------------------------------------

/// The addresses `host` names, in the order to try them, each with `port`.
/// An IP literal gives itself. Raises `NotFound` when the name has no
/// address, `TimedOut` when the resolver did not answer.
//@ posix, windows, wasip2, uefi: hand
pub fn lookup(const host: string, port: u16) panic(NetError!) -> [SocketAddr]

// --- Winsock ----------------------------------------------------------------

/// Whether the socket library has started: Winsock needs WSAStartup before
/// any other call. Its global starts Winsock before `main` in every program
/// that imports sys::net (`//@ once`); nothing reads it off Windows.
//@ windows: hand
//@ else:    => true
//@ once
pub fn ready() -> bool

// --- by hand ----------------------------------------------------------------

// --- addresses: the OS layout ------------------------------------------------

// The sockaddr layouts, the same on every target but for the first two
// bytes: macOS and the BSDs put a length byte and a one-byte family there,
// Linux and Windows a family in host order. sockaddr_in is port (big-endian)
// at 2, address at 4, 16 bytes in all; sockaddr_in6 is port at 2, flow
// label (big-endian) at 4, address at 8, scope id (host order) at 24, 28
// bytes; sockaddr_un is the path at 2.
eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv eval SIN_LEN:  bool  = true
    priv eval SUN_PATH: usize = 104
} else {
    priv eval SIN_LEN:  bool  = false
    priv eval SUN_PATH: usize = 108
}

priv eval STORE:    usize = 128
priv eval SIN_SIZE: usize = 16
// WASI aligns every sockaddr to 16 bytes: its sockaddr_in6 is 32, and
// wasi-libc refuses a shorter length
eval if defined!(__wasip2__) {
    priv eval SIN6_SIZE: usize = 32
} else {
    priv eval SIN6_SIZE: usize = 28
}

eval if backend!(uefi) {
    // the firmware has none: the numbers an UEFI OsAddr carries are Linux's
    priv fn af_inet() -> i32 {
        return sock::AF_INET
    }

    priv fn af_inet6() -> i32 {
        return sock::AF_INET6
    }

    priv fn af_unix() -> i32 {
        return sock::AF_UNIX
    }
} else if defined!(_WIN32) {
    priv fn af_inet() -> i32 {
        return winsock::AF_INET
    }

    priv fn af_inet6() -> i32 {
        return winsock::AF_INET6
    }

    priv fn af_unix() -> i32 {
        return winsock::AF_UNIX
    }
} else if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__wasip2__) {
    priv fn af_inet() -> i32 {
        return posix_socket::AF_INET
    }

    priv fn af_inet6() -> i32 {
        return posix_socket::AF_INET6
    }

    priv fn af_unix() -> i32 {
        return posix_socket::AF_UNIX
    }
}

// what `open` passes for a family and a kind, and `shutdown` for a direction
priv fn family_code(f: Family) -> i32 {
    if f == Family::V4 {
        return af_inet()
    }

    eval if !UNIX_SOCKETS {
        return af_inet6()
    } else {
        if f == Family::V6 {
            return af_inet6()
        }

        return af_unix()
    }
}

eval if defined!(_WIN32) {
    priv fn kind_code(k: Kind) -> i32 {
        if k == Kind::Stream {
            return winsock::SOCK_STREAM
        }

        return winsock::SOCK_DGRAM
    }

    priv fn shutdown_code(h: Shutdown) -> i32 = match h {
        case Shutdown::Read  => winsock::SD_RECEIVE
        case Shutdown::Write => winsock::SD_SEND
        case Shutdown::Both  => winsock::SD_BOTH
    }
} else if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__wasip2__) {
    priv fn kind_code(k: Kind) -> i32 {
        if k == Kind::Stream {
            return posix_misc::SOCK_STREAM
        }

        return posix_misc::SOCK_DGRAM
    }

    priv fn shutdown_code(h: Shutdown) -> i32 = match h {
        case Shutdown::Read  => posix_socket::SHUT_RD
        case Shutdown::Write => posix_socket::SHUT_WR
        case Shutdown::Both  => posix_socket::SHUT_RDWR
    }
}

// a u16 or u32 in the order this machine keeps it, from its bytes in memory
priv fn host16(b0: u8, b1: u8) -> u16 {
    eval if defined!(__BIG_ENDIAN__) {
        return ((b0 as u16) << 8) | (b1 as u16)
    } else {
        return (b0 as u16) | ((b1 as u16) << 8)
    }
}

extend OsAddr {
    /// The address of `a`, as the OS takes it.
    pub static fn of(a: SocketAddr) -> OsAddr {
        var o: OsAddr
        match a {
            case .V4(const ip, const port) {
                o.clear(SIN_SIZE)
                o.put_family(af_inet(), SIN_SIZE)
                o.put_be(2, port, 2)
                o.put_be(4, ip.bits, 4)
            } case .V6(const ip, const port, const flow, const scope) {
                o.clear(SIN6_SIZE)
                o.put_family(af_inet6(), SIN6_SIZE)
                o.put_be(2, port, 2)
                o.put_be(4, flow, 4)
                o.put_be(8, ip.hi, 8)
                o.put_be(16, ip.lo, 8)
                // the scope id is in host order
                eval if defined!(__BIG_ENDIAN__) {
                    o.put_be(24, scope as u64, 4)
                } else {
                    for var i: usize = 0; i < 4; ++i {
                        o._store[24 + i] = ((scope >> (8 * i) as u32) & 0xFF) as u8
                    }
                }
            }
        }

        return o
    }

    eval if UNIX_SOCKETS {
        /// The Unix socket at `path`. Raises `IoError` with kind `InvalidInput`
        /// for an empty path, a zero byte inside it, or a path longer than the
        /// OS takes (107 bytes on Linux and Windows, 103 on macOS and the BSDs,
        /// plus the zero byte; Linux also takes exactly 108 with none).
        pub static fn unix(path: [const u8;]) panic(NetError!) -> OsAddr {
            const n = path.size()
            if n == 0 || n > SUN_PATH {
                cold::fail_net(cold::invalid_input())
            }

            var o: OsAddr
            for var i: usize = 0; i < n; ++i {
                if path[i] == 0 {
                    cold::fail_net(cold::invalid_input())
                }

                o._store[2 + i] = path[i]
            }

            var size = 2 + n
            if n < SUN_PATH {
                o._store[2 + n] = 0
                size += 1
            } else {
                eval if SIN_LEN || defined!(_WIN32) {
                    cold::fail_net(cold::invalid_input())
                }
            }

            o.put_family(af_unix(), size)
            return o
        }
    } else if backend!(wasip2) {
        /// A Unix socket address. This tier has no Unix family: naming it is a
        /// compile error.
        @unavailable("wasi:sockets has no Unix family: its sockets are TCP and UDP over IPv4 and IPv6")
        pub static fn unix(path: [const u8;]) panic(NetError!) -> OsAddr {
            crash!("sys::net: a Unix socket address on a tier with none")
        }
    } else {
        /// A Unix socket address. This tier has no Unix family: naming it is a
        /// compile error.
        @unavailable("the firmware's TCP and UDP protocols have no Unix family: UEFI sockets are IPv4 and IPv6 only")
        pub static fn unix(path: [const u8;]) panic(NetError!) -> OsAddr {
            crash!("sys::net: a Unix socket address on a tier with none")
        }
    }

    eval if !backend!(linux) {
        /// Abstract Unix names are Linux's.
        @unavailable("abstract Unix names are Linux's")
        pub static fn unix_abstract(name: [const u8;]) panic(NetError!) -> OsAddr {
            crash!("sys::net: unix_abstract off Linux")
        }
    } else {
        /// The Linux abstract Unix socket `name`: a name in no file system,
        /// gone when the last socket bound to it closes. Up to 107 bytes,
        /// any of them zero.
        pub static fn unix_abstract(name: [const u8;]) panic(NetError!) -> OsAddr {
            const n = name.size()
            if n >= SUN_PATH {
                cold::fail_net(cold::invalid_input())
            }

            var o: OsAddr
            o._store[2] = 0
            for var i: usize = 0; i < n; ++i {
                o._store[3 + i] = name[i]
            }

            o.put_family(af_unix(), 3 + n)
            return o
        }
    }

    /// Whether this is a Linux abstract Unix name.
    pub fn is_abstract(const self) -> bool {
        eval if !UNIX_SOCKETS {
            return false
        } else {
            return family(self) == Family::Unix && self._len > 2 && self._store[2] == 0
        }
    }

    /// The address as text: `1.2.3.4:80`, `[::1]:80`, a Unix path as it
    /// is, an abstract name as `@name`, an unnamed socket as `(unnamed)`.
    /// A byte of a Unix name that is not UTF-8 is written `\xNN`.
    pub fn to_string(const self) -> string {
        const a? = ip(self)
        if a != null {
            return a.to_string()
        }

        const name? = unix_name(self)
        if name == null {
            return "(unknown)"
        }

        var s: string = ""
        if self.is_abstract() {
            s.push('@')
        } else if name.size() == 0 {
            return "(unnamed)"
        }

        const text? = string::from_utf8(name)
        if text != null {
            s += text
            return s
        }

        for var i: usize = 0; i < name.size(); ++i {
            const b = name[i]
            if b < 0x80 {
                s.push(b)
            } else {
                s.push('\\')
                s.push('x')
                push_hex(&s, b, 2)
            }
        }

        return s
    }

    /// The bytes the OS takes: what `sys::poll`'s `submit_connect` sends.
    pub fn bytes(const self) -> [const u8;] {
        return self._store[0..self._len as usize]
    }

    /// The whole store, for a call that fills it (`sys::poll`'s
    /// `submit_accept`); `set_size` then records what the call wrote.
    pub fn space(self) -> [u8;] {
        var all: [u8;] = self._store[0..STORE]
        return all
    }

    /// Records that a call wrote `n` bytes into `space()`.
    pub fn set_size(self, n: usize) {
        if n > STORE {
            crash!(f"sys::net::OsAddr::set_size: {n} is more than the {STORE} bytes there are")
        }

        self._len = n as u32
    }

    // --- the byte layout ---

    priv fn clear(self, n: usize) {
        for var i: usize = 0; i < n; ++i {
            self._store[i] = 0
        }
    }

    priv fn put_family(self, family: i32, size: usize) {
        eval if SIN_LEN {
            self._store[0] = size as u8
            self._store[1] = family as u8
        } else {
            const v = family as u16
            eval if defined!(__BIG_ENDIAN__) {
                self._store[0] = (v >> 8) as u8
                self._store[1] = (v & 0xFF) as u8
            } else {
                self._store[0] = (v & 0xFF) as u8
                self._store[1] = (v >> 8) as u8
            }
        }

        self._len = size as u32
    }

    priv fn get_family(const self) -> i32 {
        eval if SIN_LEN {
            return self._store[1]
        } else {
            return host16(self._store[0], self._store[1])
        }
    }

    // `n` bytes of `v` at `at`, most significant first
    priv fn put_be(self, at: usize, v: u64, n: usize) {
        for var i: usize = 0; i < n; ++i {
            self._store[at + i] = ((v >> (8 * (n - 1 - i)) as u64) & 0xFF) as u8
        }
    }

    priv fn get_be(const self, at: usize, n: usize) -> u64 {
        var v: u64 = 0
        for var i: usize = 0; i < n; ++i {
            v = (v << 8) | (self._store[at + i] as u64)
        }

        return v
    }
}

// The three below are functions, not members of `OsAddr`: a member that
// returns `Family?`, `SocketAddr?` or a nullable slice makes the backend
// need that type complete inside `OsAddr`, which it is not (the same limit
// os_str.k's `to_string` works around).

/// What the address is; null for one of another family (a Bluetooth or
/// raw address the OS gave), or none at all.
pub fn family(const a: OsAddr) -> Family? {
    if a._len < 2 {
        return null
    }

    const f = a.get_family()
    if f == af_inet() {
        return Family::V4
    }

    if f == af_inet6() {
        return Family::V6
    }

    eval if UNIX_SOCKETS {
        if f == af_unix() {
            return Family::Unix
        }
    }

    return null
}

/// The IP address and port; null for a Unix or another family's address.
pub fn ip(const a: OsAddr) -> SocketAddr? {
    const f? = family(a)
    if f == Family::V4 && a._len as usize >= SIN_SIZE - 8 {
        return SocketAddr::V4 {
            ip:   Ipv4 { bits: a.get_be(4, 4) as u32 },
            port: a.get_be(2, 2) as u16,
        }
    }

    if f == Family::V6 && a._len as usize >= SIN6_SIZE - 4 {
        var scope: u32 = 0
        if a._len as usize >= SIN6_SIZE {
            eval if defined!(__BIG_ENDIAN__) {
                scope = a.get_be(24, 4) as u32
            } else {
                for var i: usize = 0; i < 4; ++i {
                    scope = scope | ((a._store[24 + i] as u32) << (8 * i) as u32)
                }
            }
        }

        const v6 = Ipv6 { hi: a.get_be(8, 8), lo: a.get_be(16, 8) }
        return SocketAddr::V6 {
            ip:    v6,
            port:  a.get_be(2, 2) as u16,
            flow:  a.get_be(4, 4) as u32,
            scope: scope,
        }
    }

    return null
}

/// A Unix address's name: the path, or an abstract name without its
/// leading zero byte; empty for an unnamed socket. Null for an IP
/// address.
pub fn unix_name(const a: OsAddr) -> [const u8;]? {
    eval if !UNIX_SOCKETS {
        return null
    } else {
        if family(a) != Family::Unix {
            return null
        }

        const n = a._len as usize
        if n <= 2 {
            return a._store[0..0]
        }

        if a._store[2] == 0 {
            return a._store[3..n]
        }

        // the path ends at its zero byte, or at the length the OS gave
        var end: usize = 2
        while end < n && a._store[end] != 0 {
            ++end
        }

        return a._store[2..end]
    }
}

// What the generated calls pass the OS: the address, its length, and for a
// call that fills one the whole store and a length it overwrites.
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__wasip2__) {
    extend OsAddr {
        prot fn os_ptr(const self) -> unsafe *const posix_types::SockAddr {
            return unsafe ((&self._store[0]) as unsafe *const posix_types::SockAddr)
        }

        prot fn os_size(const self) -> u32 {
            return self._len
        }

        prot fn os_space(self) -> unsafe *posix_types::SockAddr {
            return unsafe ((&self._store[0]) as unsafe *posix_types::SockAddr)
        }

        prot fn os_len(self) -> unsafe *u32 {
            self._len = STORE as u32
            return unsafe &self._len
        }
    }
} else if defined!(_WIN32) {
    extend OsAddr {
        prot fn os_ptr(const self) -> unsafe *const win_types::SOCKADDR {
            return unsafe ((&self._store[0]) as unsafe *const win_types::SOCKADDR)
        }

        prot fn os_size(const self) -> i32 {
            return self._len as i32
        }

        prot fn os_space(self) -> unsafe *win_types::SOCKADDR {
            return unsafe ((&self._store[0]) as unsafe *win_types::SOCKADDR)
        }

        prot fn os_len(self) -> unsafe *i32 {
            self._len = STORE as u32
            return unsafe ((&self._len) as unsafe *i32)
        }
    }
}

// --- addresses: text ----------------------------------------------------------

// Appends `v` in lowercase hexadecimal, at least `min` digits.
priv fn push_hex(@inout s: string, v: u64, min: usize) {
    var digits: usize = 1
    while digits < 16 && (v >> (4 * digits) as u64) != 0 {
        ++digits
    }

    if digits < min {
        digits = min
    }

    for var i: usize = digits; i > 0; --i {
        const d = ((v >> (4 * (i - 1)) as u64) & 0xF) as u8
        if d < 10 {
            s.push(0x30 + d)
        } else {
            s.push(0x57 + d)
        }
    }
}

priv fn push_dec(@inout s: string, v: u64) {
    var buf: [u8; 20]
    var n:   usize    = 0
    var x             = v
    loop {
        buf[n] = (0x30 + (x % 10)) as u8
        ++n
        x = x / 10
        if x == 0 {
            break
        }
    }

    while n > 0 {
        --n
        s.push(buf[n])
    }
}

// A reader over text that is restored on a failed read, as Rust's
// read_atomically does.
priv struct Cursor {
    var b:  [const u8;]
    var at: usize       = 0
}

priv fn peek(const c: Cursor) -> u8? {
    if c.at < c.b.size() {
        return c.b[c.at]
    }

    return null
}

priv fn take(@inout c: Cursor, ch: u8) -> bool {
    if c.at < c.b.size() && c.b[c.at] == ch {
        ++c.at
        return true
    }

    return false
}

priv fn digit(ch: u8, radix: u32) -> u32? {
    if ch >= 0x30 && ch <= 0x39 {
        return ch - 0x30
    }

    if radix == 16 {
        if ch >= 0x61 && ch <= 0x66 {
            return ch - 0x61 + 10
        }

        if ch >= 0x41 && ch <= 0x46 {
            return ch - 0x41 + 10
        }
    }

    return null
}

// A number of at most `max_digits` digits (0: any) no larger than `max`.
// With `zero_prefix` false a leading zero is refused unless it is the only
// digit (RFC 6943 3.1.1: `010` would read as octal elsewhere).
priv fn read_number(@inout c:    Cursor,
                    radix:       u32,
                    max_digits:  usize,
                    max:         u64,
                    zero_prefix: bool) -> u64? {
    const start       = c.at
    var   v:    u64   = 0
    var   n:    usize = 0
    loop {
        const ch? = peek(c)
        if ch == null {
            break
        }

        const d? = digit(ch, radix)
        if d == null {
            break
        }

        if n == 1 && v == 0 && !zero_prefix {
            c.at = start
            return null
        }

        v = v * (radix as u64) + (d as u64)
        ++n
        ++c.at
        if v > max || (max_digits != 0 && n > max_digits) {
            c.at = start
            return null
        }
    }

    if n == 0 {
        c.at = start
        return null
    }

    return v
}

priv fn read_v4(@inout c: Cursor) -> Ipv4? {
    const start     = c.at
    var   bits: u32 = 0
    for var i: usize = 0; i < 4; ++i {
        if i > 0 && !take(&c, 0x2E) {
            c.at = start
            return null
        }

        const part? = read_number(&c, 10, 3, 255, false)
        if part == null {
            c.at = start
            return null
        }

        bits = (bits << 8) | (part as u32)
    }

    return Ipv4 { bits: bits }
}

// Colon-separated groups into `groups[0..limit]`, an IPv4 tail allowed as
// the last two. (how many, whether the tail was IPv4).
priv fn read_groups(@inout c: Cursor, @inout groups: [u16;], limit: usize) -> (usize, bool) {
    for var i: usize = 0; i < limit; ++i {
        const before = c.at
        if i > 0 && !take(&c, 0x3A) {
            c.at = before
            return (i, false)
        }

        if i < limit - 1 {
            const v4? = read_v4(&c)
            if v4 != null {
                groups[i]     = (v4.bits >> 16) as u16
                groups[i + 1] = (v4.bits & 0xFFFF) as u16
                return (i + 2, true)
            }
        }

        const g? = read_number(&c, 16, 4, 0xFFFF, true)
        if g == null {
            c.at = before
            return (i, false)
        }

        groups[i] = g as u16
    }

    return (limit, false)
}

priv fn read_v6(@inout c: Cursor) -> Ipv6? {
    const start           = c.at
    var   store: [u16; 8] = [0, 0, 0, 0, 0, 0, 0, 0]
    var   head:  [u16;]   = store[0..8]
    const front           = read_groups(&c, &head, 8)
    if front.0 < 8 {
        // an IPv4 part only ends an address; then `::` stands for the missing groups
        if front.1 || !take(&c, 0x3A) || !take(&c, 0x3A) {
            c.at = start
            return null
        }

        var   back_store: [u16; 7] = [0, 0, 0, 0, 0, 0, 0]
        var   back:       [u16;]   = back_store[0..7]
        const tail                 = read_groups(&c, &back, 7 - front.0)
        for var i: usize = 0; i < tail.0; ++i {
            store[8 - tail.0 + i] = back_store[i]
        }
    }

    var hi: u64 = 0
    var lo: u64 = 0
    for var i: usize = 0; i < 4; ++i {
        hi = (hi << 16) | (store[i] as u64)
        lo = (lo << 16) | (store[4 + i] as u64)
    }

    return Ipv6 { hi: hi, lo: lo }
}

priv fn read_port(@inout c: Cursor) -> u16? {
    const start = c.at
    if !take(&c, 0x3A) {
        return null
    }

    const p? = read_number(&c, 10, 0, 0xFFFF, true)
    if p == null {
        c.at = start
        return null
    }

    return p as u16
}

priv fn read_socket_addr(@inout c: Cursor) -> SocketAddr? {
    const start = c.at
    const v4?   = read_v4(&c)
    if v4 != null {
        const port? = read_port(&c)
        if port != null {
            return SocketAddr::V4 { ip: v4, port: port }
        }
    }

    c.at = start
    if !take(&c, 0x5B) {
        return null
    }

    const v6? = read_v6(&c)
    if v6 == null {
        c.at = start
        return null
    }

    var scope: u32 = 0
    if take(&c, 0x25) {
        const s? = read_number(&c, 10, 0, 0xFFFFFFFF, true)
        if s == null {
            c.at = start
            return null
        }

        scope = s as u32
    }

    if !take(&c, 0x5D) {
        c.at = start
        return null
    }

    const port? = read_port(&c)
    if port == null {
        c.at = start
        return null
    }

    return SocketAddr::V6 { ip: v6, port: port, flow: 0, scope: scope }
}

extend Ipv4 {
    /// `a.b.c.d`: four decimal parts, each at most 255 and without a
    /// leading zero. Anything else is null.
    pub static fn parse(const text: string) -> Ipv4? {
        var   c   = Cursor { b: text.bytes() }
        const ip? = read_v4(&c)
        if ip == null || c.at != c.b.size() {
            return null
        }

        return ip
    }

    /// Dotted decimal.
    pub fn to_string(const self) -> string {
        var s: string = ""
        for var i: usize = 0; i < 4; ++i {
            if i > 0 {
                s.push('.')
            }

            push_dec(&s, (self.bits >> (24 - 8 * i) as u32) & 0xFF)
        }

        return s
    }
}

extend Ipv6 {
    /// RFC 4291 text: eight groups of up to four hex digits, at most one
    /// `::` for a run of zero groups, an IPv4 address as the last two
    /// groups. Anything else is null.
    pub static fn parse(const text: string) -> Ipv6? {
        var   c   = Cursor { b: text.bytes() }
        const ip? = read_v6(&c)
        if ip == null || c.at != c.b.size() {
            return null
        }

        return ip
    }

    /// RFC 5952 text: lowercase, the longest run of two or more zero groups
    /// as `::` (the first of equal runs), `::ffff:a.b.c.d` for an IPv4
    /// address mapped into IPv6.
    pub fn to_string(const self) -> string {
        var s: string = ""
        if self.hi == 0 && (self.lo >> 32) == 0xFFFF {
            s += "::ffff:"
            s += Ipv4 { bits: (self.lo & 0xFFFFFFFF) as u32 }.to_string()
            return s
        }

        var g: [u16; 8] = [0, 0, 0, 0, 0, 0, 0, 0]
        for var i: usize = 0; i < 4; ++i {
            g[i]     = ((self.hi >> (48 - 16 * i) as u64) & 0xFFFF) as u16
            g[4 + i] = ((self.lo >> (48 - 16 * i) as u64) & 0xFFFF) as u16
        }

        // the longest run of zero groups
        var best_at:  usize = 0
        var best_len: usize = 0
        var run_at:   usize = 0
        var run_len:  usize = 0
        for var i: usize = 0; i < 8; ++i {
            if g[i] == 0 {
                if run_len == 0 {
                    run_at = i
                }

                ++run_len
                if run_len > best_len {
                    best_at  = run_at
                    best_len = run_len
                }
            } else {
                run_len = 0
            }
        }

        if best_len < 2 {
            best_len = 0
        }

        var i: usize = 0
        while i < 8 {
            if best_len != 0 && i == best_at {
                s += "::"
                i += best_len
                continue
            }

            if i > 0 && !(best_len != 0 && i == best_at + best_len) {
                s.push(':')
            }

            push_hex(&s, g[i], 1)
            ++i
        }

        return s
    }
}

extend SocketAddr {
    /// `a.b.c.d:port`, `[v6]:port` or `[v6%scope]:port` with a decimal scope.
    /// Anything else is null.
    pub static fn parse(const text: string) -> SocketAddr? {
        var   c  = Cursor { b: text.bytes() }
        const a? = read_socket_addr(&c)
        if a == null || c.at != c.b.size() {
            return null
        }

        return a
    }

    /// `a.b.c.d:port`, or `[v6]:port` (`[v6%scope]:port` with a scope).
    pub fn to_string(const self) -> string {
        var s: string = ""
        match self {
            case .V4(const ip, const port) {
                s += ip.to_string()
                s.push(':')
                push_dec(&s, port)
            } case .V6(const ip, const port, const flow, const scope) {
                s.push('[')
                s += ip.to_string()
                if scope != 0 {
                    s.push('%')
                    push_dec(&s, scope)
                }

                s.push(']')
                s.push(':')
                push_dec(&s, port)
            }
        }

        return s
    }

    /// The port.
    pub fn port(const self) -> u16 {
        match self {
            case .V4(const ip, const port) {
                return port
            } case .V6(const ip, const port, const flow, const scope) {
                return port
            }
        }
    }
}

// --- options: one setsockopt or getsockopt with a value in memory ---------

eval if defined!(__linux__) {
    priv fn set_raw(s: RawHandle, level: i32, name: i32, at: unsafe *const void, size: u32) unsafe panic(NetError!) {
        const r = linux_sys::setsockopt(s.value as i32, level, name, at, size)
        if (r as usize) >= cold::ERR_MIN {
            cold::deny_search_if((-r) as i32, s.value as i32)
            cold::net_neg_trap(r)
        }
    }

    priv fn get_raw(s: RawHandle, level: i32, name: i32, at: unsafe *void, size: u32) unsafe panic(NetError!) {
        var n = size
        const r = linux_sys::getsockopt(
            s.value as i32,
            level,
            name,
            at,
            unsafe &n,
        )

        if (r as usize) >= cold::ERR_MIN {
            cold::deny_search_if((-r) as i32, s.value as i32)
            cold::net_neg_trap(r)
        }
    }
} else if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__wasip2__) {
    priv fn set_raw(s: RawHandle, level: i32, name: i32, at: unsafe *const void, size: u32) unsafe panic(NetError!) {
        if posix_libc::setsockopt(s.value as i32, level, name, at, size) == -1 {
            cold::net_errno_trap()
        }
    }

    priv fn get_raw(s: RawHandle, level: i32, name: i32, at: unsafe *void, size: u32) unsafe panic(NetError!) {
        var n: posix_types::SockLen = size
        if posix_libc::getsockopt(s.value as i32, level, name, at, unsafe &n) == -1 {
            cold::net_errno_trap()
        }
    }
} else if defined!(_WIN32) {
    priv inline fn sock(s: RawHandle) -> win_types::SOCKET {
        return s.value as win_types::SOCKET
    }

    priv fn set_raw(s: RawHandle, level: i32, name: i32, at: unsafe *const void, size: u32) unsafe panic(NetError!) {
        if win::setsockopt(
            sock(s),
            level,
            name,
            at as unsafe *const c_char,
            size as i32,
        ) == win_misc::SOCKET_ERROR {
            cold::net_wsa_trap()
        }
    }

    priv fn get_raw(s: RawHandle, level: i32, name: i32, at: unsafe *void, size: u32) unsafe panic(NetError!) {
        var n = size as i32
        if win::getsockopt(
            sock(s),
            level,
            name,
            at as unsafe *c_char,
            unsafe &n,
        ) == win_misc::SOCKET_ERROR {
            cold::net_wsa_trap()
        }
    }
}

// the options of the hosted targets go through setsockopt
eval if !backend!(uefi) {
    priv fn set_int(s: RawHandle, level: i32, name: i32, v: i32) panic(NetError!) {
        unsafe set_raw(s, level, name, (unsafe &v) as unsafe *const void, 4)
    }

    priv fn get_int(s: RawHandle, level: i32, name: i32) panic(NetError!) -> i32 {
        var v: i32 = 0
        unsafe get_raw(s, level, name, (unsafe &v) as unsafe *void, 4)
        return v
    }
}

// whole microseconds, rounded up; 0 for none
priv fn whole_us(ns: u64?) -> u64 {
    if ns == null {
        return 0
    }

    return ns / 1000 + (if ns % 1000 != 0 => 1 else => 0)
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(__wasip2__) {
    eval if !defined!(__wasip2__) {
        priv fn tcp_level() -> i32 {
            return posix_in::IPPROTO_TCP
        }

        priv fn set_nodelay_posix(s: RawHandle, on: bool) panic(NetError!) {
            set_int(s, tcp_level(), posix_misc::TCP_NODELAY, on as i32)
        }

        priv fn nodelay_posix(s: RawHandle) panic(NetError!) -> bool {
            return get_int(s, tcp_level(), posix_misc::TCP_NODELAY) != 0
        }
    }

    priv fn set_reuse_address_posix(s: RawHandle, on: bool) panic(NetError!) {
        set_int(
            s,
            posix_socket::SOL_SOCKET,
            posix_socket::SO_REUSEADDR,
            on as i32,
        )
    }

    priv fn set_nonblocking_posix(s: RawHandle, on: bool) panic(NetError!) {
        eval if defined!(__linux__) {
            const flags = unsafe linux_sys::fcntl(
                s.value as i32,
                posix_fcntl::F_GETFL,
                0,
            )

            if (flags as usize) >= cold::ERR_MIN {
                cold::net_neg_trap(flags)
            }

            var want = (flags as i32) & ~posix_fcntl::O_NONBLOCK
            if on {
                want = want | posix_fcntl::O_NONBLOCK
            }

            if want != flags as i32 {
                const r = unsafe linux_sys::fcntl(
                    s.value as i32,
                    posix_fcntl::F_SETFL,
                    want as usize,
                )

                if (r as usize) >= cold::ERR_MIN {
                    cold::deny_search_if((-r) as i32, s.value as i32)
                    cold::net_neg_trap(r)
                }
            }
        } else {
            const flags = posix_libc::fcntl(
                s.value as i32,
                posix_fcntl::F_GETFL,
                0,
            )

            if flags == -1 {
                cold::net_errno_trap()
            }

            var want = flags & ~posix_fcntl::O_NONBLOCK
            if on {
                want = want | posix_fcntl::O_NONBLOCK
            }

            if want != flags
                && posix_libc::fcntl(s.value as i32, posix_fcntl::F_SETFL, want) == -1 {
                cold::net_errno_trap()
            }
        }
    }

    priv fn set_timeout(s: RawHandle, ns: u64?, write: bool) panic(NetError!) {
        const us = whole_us(ns)
        eval if defined!(__linux__) {
            // the kernel's own timeval and option numbers: 64-bit seconds on every arch
            var tv: linux_types::KernelSockTimeval
            tv.tv_sec  = (us / 1000000) as i64
            tv.tv_usec = (us % 1000000) as i64
            const name = if write => linux_socket::SO_SNDTIMEO else => linux_socket::SO_RCVTIMEO
            unsafe set_raw(
                s,
                posix_socket::SOL_SOCKET,
                name,
                (unsafe &tv) as unsafe *const void,
                sizeof linux_types::KernelSockTimeval as u32,
            )
        } else {
            var tv: posix_types::Timeval
            tv.tv_sec  = (us / 1000000) as i64
            tv.tv_usec = (us % 1000000) as i32
            const name = if write => bsd_socket::SO_SNDTIMEO else => bsd_socket::SO_RCVTIMEO
            unsafe set_raw(
                s,
                posix_socket::SOL_SOCKET,
                name,
                (unsafe &tv) as unsafe *const void,
                sizeof posix_types::Timeval as u32,
            )
        }
    }

    priv fn set_read_timeout_posix(s: RawHandle, ns: u64?) panic(NetError!) {
        set_timeout(s, ns, false)
    }

    priv fn set_write_timeout_posix(s: RawHandle, ns: u64?) panic(NetError!) {
        set_timeout(s, ns, true)
    }

    eval if !defined!(__wasip2__) {
        priv fn set_linger_posix(s: RawHandle, seconds: u32?) panic(NetError!) {
            var l: posix_types::Linger
            l.l_onoff  = 0
            l.l_linger = 0
            if seconds != null {
                l.l_onoff  = 1
                l.l_linger = cold::clamp_i32(seconds as usize)
            }

            // macOS counts SO_LINGER in clock ticks; SO_LINGER_SEC is seconds
            eval if defined!(__APPLE__) {
                const name = bsd_socket::SO_LINGER_SEC as i32
            } else {
                const name = posix_socket::SO_LINGER as i32
            }

            unsafe set_raw(
                s,
                posix_socket::SOL_SOCKET,
                name,
                (unsafe &l) as unsafe *const void,
                sizeof posix_types::Linger as u32,
            )
        }
    }

    // Whether `s` is in blocking mode.
    priv fn blocking(s: RawHandle) -> bool {
        eval if defined!(__linux__) {
            const flags = unsafe linux_sys::fcntl(
                s.value as i32,
                posix_fcntl::F_GETFL,
                0,
            )

            return (flags as usize) < cold::ERR_MIN
                && ((flags as i32) & posix_fcntl::O_NONBLOCK) == 0
        } else {
            const flags = posix_libc::fcntl(
                s.value as i32,
                posix_fcntl::F_GETFL,
                0,
            )

            return flags != -1 && (flags & posix_fcntl::O_NONBLOCK) == 0
        }
    }

    // A blocking socket answers EAGAIN (or, for connect, EINPROGRESS) only
    // when SO_RCVTIMEO or SO_SNDTIMEO ran out: that is TimedOut, as Windows'
    // WSAETIMEDOUT is, so a program reads the same everywhere. A
    // non-blocking socket keeps the code's own meaning.
    priv fn ran_out(s: RawHandle, code: i32) panic(NetError!) -> usize {
        if blocking(s) {
            panic TimedOut { code: code }
        }

        cold::fail_net(code)
        return 0
    }

    priv fn ran_out_accept(s: RawHandle, code: i32) panic(NetError!) -> Socket {
        ran_out(s, code)
        crash!("sys::net::accept: a would-block code was not raised")
    }

    // Finishes a connect a signal cut short: the kernel goes on with it, so
    // it is waited for with poll and its result read from SO_ERROR.
    priv fn finish_connect(s: RawHandle) panic(NetError!) {
        var p: posix_types::PollFd
        p.fd     = s.value as i32
        p.events = posix_misc::POLLOUT
        loop {
            p.revents = 0
            if unsafe posix_libc::poll(unsafe &p, 1, -1) != -1 {
                break
            }

            const code = cold::libc_code()
            if !cold::interrupted(code) {
                cold::trap_misuse(code)
                cold::fail_net(code)
            }
        }

        const err = get_int(s, posix_socket::SOL_SOCKET, posix_socket::SO_ERROR)
        if err != 0 {
            cold::fail_net(err)
        }
    }

    priv fn connect_posix(s: RawHandle, const addr: OsAddr) panic(NetError!) {
        eval if defined!(__linux__) {
            const r = unsafe linux_sys::connect(
                s.value as i32,
                addr.os_ptr(),
                addr.os_size(),
            )

            if (r as usize) < cold::ERR_MIN {
                return
            }

            const code = (-r) as i32
        } else {
            if unsafe posix_libc::connect(
                s.value as i32,
                addr.os_ptr(),
                addr.os_size(),
            ) == 0 {
                return
            }

            const code = cold::libc_code()
        }

        if cold::interrupted(code) {
            finish_connect(s)
            return
        }

        if code == posix_errno::EINPROGRESS {
            ran_out(s, code)
        }

        // only Linux's search handle answers a socket call with EBADF
        eval if defined!(__linux__) {
            cold::deny_search_if(code, s.value as i32)
        }

        cold::trap_misuse(code)
        cold::fail_net(code)
    }

    // EAI codes are not errno values: each is raised as the errno that
    // names the same condition, so it translates like any other.
    priv fn fail_lookup(rc: i32) panic(NetError!) {
        if rc == posix_misc::EAI_SYSTEM as i32 {
            cold::fail_net(cold::libc_code())
        }

        cold::fail_net(
            match rc {
                case posix_misc::EAI_NONAME, posix_misc::EAI_NODATA => posix_errno::ENOENT
                case posix_misc::EAI_AGAIN  => posix_errno::ETIMEDOUT
                case posix_misc::EAI_MEMORY => posix_errno::ENOMEM
                case posix_misc::EAI_FAMILY, posix_misc::EAI_SOCKTYPE, posix_misc::EAI_SERVICE => posix_errno::EAFNOSUPPORT
                default => posix_errno::EIO
            },
        )
    }

    priv fn lookup_posix(const host: string, port: u16) panic(NetError!) -> [SocketAddr] {
        var name = CPath(OsStr::of(host))
        if name.invalid() {
            cold::fail_net(cold::invalid_input())
        }

        var hints: posix_types::AddrInfo
        hints.ai_family   = posix_socket::AF_UNSPEC
        hints.ai_socktype = posix_misc::SOCK_STREAM
        var res: unsafe *posix_types::AddrInfo = &null
        const rc = unsafe posix_libc::getaddrinfo(
            name.c_ptr(),
            &null,
            unsafe &hints,
            unsafe &res,
        )

        if rc != 0 {
            fail_lookup(rc)
        }

        var        out: [SocketAddr] = []
        var unsafe *p                = res
        while p != &null {
            unsafe {
                take_ai(
                    p->ai_addr as unsafe *const u8,
                    p->ai_addrlen as usize,
                    port,
                    &out,
                )

                p = p->ai_next
            }
        }

        unsafe posix_libc::freeaddrinfo(res)
        return out
    }

    // WASI preview 2 runs the code above on wasi-libc's calls. Its
    // sockets have no receive or send limit on UDP (wasi-libc keeps
    // SO_RCVTIMEO for TCP alone), so sys keeps both limits itself, per
    // descriptor, and every send, receive and connect of a blocking socket
    // waits for readiness within them: one rule for TCP and UDP. 0: none.
    eval if defined!(__wasip2__) {
        priv static read_limits:  [u64]
        priv static write_limits: [u64]

        priv fn put_limit(@inout t: [u64], s: RawHandle, ns: u64) {
            const fd = s.value as usize
            if t.size() <= fd {
                if ns == 0 {
                    return
                }

                t.resize(fd + 1, 0)
            }

            t[fd] = ns
        }

        priv fn limit_of(const t: [u64], s: RawHandle) -> u64 {
            const fd = s.value as usize
            return if fd < t.size() => t[fd] else => 0
        }

        prot fn forget_limits(s: RawHandle) {
            if s.value >= 0 {
                put_limit(&read_limits, s, 0)
                put_limit(&write_limits, s, 0)
            }
        }

        // The deadline of a call on `s` that waits for `write`, or null when
        // it never times out: no limit, or a non-blocking socket.
        priv fn deadline_of(s: RawHandle, write: bool) -> u64? {
            const ns = if write => limit_of(write_limits, s) else => limit_of(read_limits, s)
            if ns == 0 || !blocking(s) {
                return null
            }

            return time::monotonic_ns() + ns
        }

        // Waits until `s` is ready for `write`, or `deadline` passes: TimedOut.
        priv fn wait_ready(s: RawHandle, write: bool, deadline: u64) panic(NetError!) {
            var p: posix_types::PollFd
            p.fd     = s.value as i32
            p.events = if write => posix_misc::POLLOUT else => posix_misc::POLLIN
            loop {
                const now = time::monotonic_ns()
                if now >= deadline {
                    panic TimedOut { code: posix_errno::ETIMEDOUT }
                }

                // whole milliseconds, rounded up so the limit is never cut short
                const left = deadline - now
                var   ms   = left / 1000000
                if left % 1000000 != 0 {
                    ms = ms + 1
                }

                p.revents = 0
                const r = unsafe posix_libc::poll(
                    unsafe &p,
                    1,
                    cold::clamp_i32(ms as usize),
                )

                if r > 0 {
                    return
                }

                if r == -1 {
                    const code = cold::libc_code()
                    if !cold::interrupted(code) {
                        cold::trap_misuse(code)
                        cold::fail_net(code)
                    }
                }
            }
        }

        // One send or receive, `addr` / `len` as sendto and recvfrom take
        // them. Within a deadline the call does not wait (poll may call a
        // stream ready before it is) and readiness is waited for between
        // tries.
        priv fn transfer(s:     RawHandle,
                         write: bool,
                         at:    unsafe *void,
                         n:     usize,
                         addr:  unsafe *posix_types::SockAddr,
                         alen:  unsafe *posix_types::SockLen) unsafe panic(NetError!) -> usize {
            const deadline? = deadline_of(s, write)
            const flags = if deadline == null => 0 else => posix_misc::MSG_DONTWAIT
            var to_len: posix_types::SockLen = 0
            if alen != &null {
                to_len = *alen
            }

            loop {
                var r: isize = 0
                if write {
                    r = posix_libc::sendto(
                        s.value as i32,
                        at,
                        n,
                        flags,
                        addr,
                        to_len,
                    )
                } else {
                    r = posix_libc::recvfrom(
                        s.value as i32,
                        at,
                        n,
                        flags,
                        addr,
                        alen,
                    )
                }

                if r >= 0 {
                    return r as usize
                }

                const code = cold::libc_code()
                if cold::interrupted(code) {
                    continue
                }

                if cold::would_block(code) && deadline != null {
                    wait_ready(s, write, deadline)
                    continue
                }

                if cold::would_block(code) {
                    return ran_out(s, code)
                }

                cold::trap_misuse(code)
                cold::fail_net(code)
            }
        }

        priv fn send_wasip2(s: RawHandle, bytes: [const u8;]) panic(NetError!) -> usize {
            if bytes.size() == 0 {
                return 0
            }

            return unsafe transfer(
                s,
                true,
                (unsafe &bytes[0]) as unsafe *const void as unsafe *void,
                bytes.size(),
                &null,
                &null,
            )
        }

        priv fn recv_wasip2(s: RawHandle, @inout buf: [u8;]) panic(NetError!) -> usize {
            if buf.size() == 0 {
                return 0
            }

            return unsafe transfer(
                s,
                false,
                (unsafe &buf[0]) as unsafe *void,
                buf.size(),
                &null,
                &null,
            )
        }

        priv fn send_to_wasip2(s: RawHandle, bytes: [const u8;], const to: OsAddr) panic(NetError!) -> usize {
            var len: posix_types::SockLen = to.os_size()
            var at:  unsafe *void         = &null
            if bytes.size() != 0 {
                at = unsafe ((unsafe &bytes[0]) as unsafe *const void as unsafe *void)
            }

            return unsafe transfer(
                s,
                true,
                at,
                bytes.size(),
                to.os_ptr() as unsafe *posix_types::SockAddr,
                unsafe &len,
            )
        }

        priv fn recv_from_wasip2(s: RawHandle, @inout buf: [u8;], @inout from: OsAddr) panic(NetError!) -> usize {
            var at: unsafe *void = &null
            if buf.size() != 0 {
                at = unsafe ((unsafe &buf[0]) as unsafe *void)
            }

            return unsafe transfer(
                s,
                false,
                at,
                buf.size(),
                from.os_space(),
                from.os_len(),
            )
        }

        // A connect within the write limit: started without waiting, then
        // waited for as writable, as the kernel does with SO_SNDTIMEO.
        priv fn connect_wasip2(s: RawHandle, const addr: OsAddr) panic(NetError!) {
            const deadline? = deadline_of(s, true)
            if deadline == null {
                connect_posix(s, addr)
                return
            }

            set_nonblocking_posix(s, true)
            try {
                if unsafe posix_libc::connect(
                    s.value as i32,
                    addr.os_ptr(),
                    addr.os_size(),
                ) != 0 {
                    const code = cold::libc_code()
                    if code != posix_errno::EINPROGRESS && !cold::interrupted(code) {
                        cold::trap_misuse(code)
                        cold::fail_net(code)
                    }

                    wait_ready(s, true, deadline)
                    const err = get_int(
                        s,
                        posix_socket::SOL_SOCKET,
                        posix_socket::SO_ERROR,
                    )

                    if err != 0 {
                        cold::fail_net(err)
                    }
                }
            } catch e {
                set_nonblocking_posix(s, false)
                panic e
            }

            set_nonblocking_posix(s, false)
        }

        priv fn set_nonblocking_wasip2(s: RawHandle, on: bool) panic(NetError!) {
            set_nonblocking_posix(s, on)
        }

        priv fn set_read_timeout_wasip2(s: RawHandle, ns: u64?) panic(NetError!) {
            var v: u64 = 0
            if ns != null {
                v = ns
            }

            put_limit(&read_limits, s, v)
        }

        priv fn set_write_timeout_wasip2(s: RawHandle, ns: u64?) panic(NetError!) {
            var v: u64 = 0
            if ns != null {
                v = ns
            }

            put_limit(&write_limits, s, v)
        }

        priv fn lookup_wasip2(const host: string, port: u16) panic(NetError!) -> [SocketAddr] {
            return lookup_posix(host, port)
        }
    }
} else if defined!(_WIN32) {
    priv fn set_nodelay_windows(s: RawHandle, on: bool) panic(NetError!) {
        set_int(s, winsock::IPPROTO_TCP, winsock::TCP_NODELAY, on as i32)
    }

    priv fn nodelay_windows(s: RawHandle) panic(NetError!) -> bool {
        return get_int(s, winsock::IPPROTO_TCP, winsock::TCP_NODELAY) != 0
    }

    priv fn set_timeout(s: RawHandle, ns: u64?, write: bool) panic(NetError!) {
        // whole milliseconds; 0 is no limit
        const us = whole_us(ns)
        var   ms = us / 1000 + (if us % 1000 != 0 => 1 else => 0)
        if ms > 0xFFFFFFFE {
            ms = 0xFFFFFFFE
        }

        var   v    = ms as u32
        const name = if write => winsock::SO_SNDTIMEO else => winsock::SO_RCVTIMEO
        unsafe set_raw(
            s,
            winsock::SOL_SOCKET,
            name,
            (unsafe &v) as unsafe *const void,
            4,
        )
    }

    priv fn set_read_timeout_windows(s: RawHandle, ns: u64?) panic(NetError!) {
        set_timeout(s, ns, false)
    }

    priv fn set_write_timeout_windows(s: RawHandle, ns: u64?) panic(NetError!) {
        set_timeout(s, ns, true)
    }

    priv fn set_linger_windows(s: RawHandle, seconds: u32?) panic(NetError!) {
        var l: win_types::LINGER
        l.l_onoff  = 0
        l.l_linger = 0
        if seconds != null {
            l.l_onoff  = 1
            l.l_linger = (if seconds > 0xFFFF => 0xFFFF else => seconds) as u16
        }

        unsafe set_raw(
            s,
            winsock::SOL_SOCKET,
            winsock::SO_LINGER,
            (unsafe &l) as unsafe *const void,
            sizeof win_types::LINGER as u32,
        )
    }

    priv fn ready_windows() -> bool {
        var d: win_types::WSADATA
        return unsafe win::WSAStartup(win::makeword(2, 2), unsafe &d) == 0
    }

    // A datagram longer than the buffer: Windows fills the buffer and fails
    // with WSAEMSGSIZE, where POSIX returns the cut size. The cut size it is,
    // so a program reads the same everywhere.
    priv fn received(r: i32, size: usize) panic(NetError!) -> usize {
        if r != win_misc::SOCKET_ERROR {
            return r as usize
        }

        const code = cold::wsa_code()
        if code == wsaerror::WSAEMSGSIZE {
            return size
        }

        cold::trap_misuse(code)
        cold::fail_net(code)
        return 0
    }

    priv fn recv_windows(s: RawHandle, @inout buf: [u8;]) panic(NetError!) -> usize {
        const n                  = cold::clamp_i32(buf.size())
        var   at: unsafe *c_char = &null
        if n != 0 {
            at = unsafe ((&buf[0]) as unsafe *u8 as unsafe *c_char)
        }

        return received(unsafe win::recv(sock(s), at, n, 0), n as usize)
    }

    priv fn recv_from_windows(s: RawHandle, @inout buf: [u8;], @inout from: OsAddr) panic(NetError!) -> usize {
        const n                  = cold::clamp_i32(buf.size())
        var   at: unsafe *c_char = &null
        if n != 0 {
            at = unsafe ((&buf[0]) as unsafe *u8 as unsafe *c_char)
        }

        return received(
            unsafe win::recvfrom(
                sock(s),
                at,
                n,
                0,
                from.os_space(),
                from.os_len(),
            ),
            n as usize,
        )
    }

    priv fn accept_windows(s: RawHandle, @inout peer: OsAddr) panic(NetError!) -> Socket {
        const n = unsafe win::accept(sock(s), peer.os_space(), peer.os_len())
        if n == win_misc::INVALID_SOCKET {
            cold::net_sentinel_trap()
        }

        // a socket accept makes is inherited unless told otherwise
        var out = unsafe Socket::adopt(RawHandle { value: n as isize })
        if win::SetHandleInformation(
            unsafe (n as usize as win_types::HANDLE),
            winbase::HANDLE_FLAG_INHERIT,
            0,
        ) == 0 {
            cold::net_bool()
        }

        return out
    }

    priv fn lookup_windows(const host: string, port: u16) panic(NetError!) -> [SocketAddr] {
        var name = WPath(OsStr::of(host), true)
        if name.invalid() {
            cold::fail_net(cold::path_error(name.nul()))
        }

        var hints: win_types::ADDRINFOW
        hints.ai_family   = winsock::AF_UNSPEC
        hints.ai_socktype = winsock::SOCK_STREAM
        var res: unsafe *win_types::ADDRINFOW = &null
        const rc = unsafe win::GetAddrInfoW(
            name.c_ptr(),
            &null,
            unsafe &hints,
            unsafe &res,
        )

        if rc != 0 {
            cold::fail_net(rc)
        }

        var        out: [SocketAddr] = []
        var unsafe *p                = res
        while p != &null {
            unsafe {
                take_ai(
                    p->ai_addr as unsafe *const u8,
                    p->ai_addrlen,
                    port,
                    &out,
                )

                p = p->ai_next
            }
        }

        unsafe win::FreeAddrInfoW(res)
        return out
    }
}

// Adds the IP address of one lookup result, with `port`; a result of
// another family is skipped.
priv fn take_ai(at:         unsafe *const u8,
                size:       usize,
                with_port:  u16,
                @inout out: [SocketAddr]) unsafe {
    if at == &null || size > STORE {
        return
    }

    var a: OsAddr
    for var i: usize = 0; i < size; ++i {
        a._store[i] = *(at + i)
    }

    a._len = size as u32
    const got? = ip(a)
    if got == null {
        return
    }

    match got {
        case .V4(const ip, const port) {
            out.push(SocketAddr::V4 { ip: ip, port: with_port })
        } case .V6(const ip, const port, const flow, const scope) {
            out.push(
                SocketAddr::V6 { ip: ip, port: with_port, flow: flow, scope: scope },
            )
        }
    }
}

eval if defined!(__APPLE__) {
    // macOS has no SOCK_CLOEXEC: the flag and SO_NOSIGPIPE are set after the
    // call, so a program started on another thread in between inherits it
    priv fn seal_darwin(fd: i32) panic(NetError!) {
        if posix_libc::fcntl(fd, posix_fcntl::F_SETFD, posix_fcntl::FD_CLOEXEC) == -1 {
            const code = cold::libc_code()
            posix_libc::close(fd)
            cold::fail_net(code)
        }

        var one: i32 = 1
        if unsafe posix_libc::setsockopt(
            fd,
            posix_socket::SOL_SOCKET,
            bsd_socket::SO_NOSIGPIPE,
            (unsafe &one) as unsafe *const void,
            4,
        ) == -1 {
            const code = cold::libc_code()
            posix_libc::close(fd)
            cold::fail_net(code)
        }
    }

    priv fn open_darwin(family: Family, kind: Kind) panic(NetError!) -> Socket {
        const fd = posix_libc::socket(family_code(family), kind_code(kind), 0)
        if fd == -1 {
            cold::net_errno()
        }

        seal_darwin(fd)
        return unsafe Socket::adopt(RawHandle { value: fd as isize })
    }

    priv fn accept_darwin(s: RawHandle, @inout peer: OsAddr) panic(NetError!) -> Socket {
        loop {
            const fd = unsafe posix_libc::accept(
                s.value as i32,
                peer.os_space(),
                peer.os_len(),
            )

            if fd != -1 {
                seal_darwin(fd)
                return unsafe Socket::adopt(RawHandle { value: fd as isize })
            }

            const code = cold::libc_code()
            if cold::would_block(code) {
                return ran_out_accept(s, code)
            }

            if !cold::interrupted(code) {
                cold::trap_misuse(code)
                cold::fail_net(code)
            }
        }
    }
}

// --- UEFI: the firmware's network protocols (standin/netefi.k) ---------------

eval if backend!(uefi) {
    priv fn open_uefi(family: Family, kind: Kind) panic(NetError!) -> Socket {
        const h = netefi::open(family == Family::V6, kind == Kind::Datagram)
        return unsafe Socket::adopt(RawHandle { value: h })
    }

    priv fn close_uefi(@move s: Socket) panic(NetError!) {
        netefi::close(Socket::release(s).value)
    }

    priv fn close_raw_uefi(s: RawHandle) panic(NetError!) {
        netefi::close(s.value)
    }

    priv fn bind_uefi(s: RawHandle, const addr: OsAddr) panic(NetError!) {
        netefi::bind(s.value, addr.bytes())
    }

    priv fn listen_uefi(s: RawHandle, backlog: i32) panic(NetError!) {
        netefi::listen(s.value, backlog)
    }

    priv fn connect_uefi(s: RawHandle, const addr: OsAddr) panic(NetError!) {
        netefi::connect(s.value, addr.bytes())
    }

    priv fn accept_uefi(s: RawHandle, @inout peer: OsAddr) panic(NetError!) -> Socket {
        var   n: usize = 0
        const h        = netefi::accept(s.value, peer.space(), &n)
        peer.set_size(n)
        return unsafe Socket::adopt(RawHandle { value: h })
    }

    priv fn shutdown_uefi(s: RawHandle, how: Shutdown) panic(NetError!) {
        match how {
            case Shutdown::Read {
                netefi::shutdown(s.value, netefi::SHUT_READ)
            } case Shutdown::Write {
                netefi::shutdown(s.value, netefi::SHUT_WRITE)
            } case Shutdown::Both {
                netefi::shutdown(s.value, netefi::SHUT_BOTH)
            }
        }
    }

    priv fn send_uefi(s: RawHandle, bytes: [const u8;]) panic(NetError!) -> usize {
        return netefi::send(s.value, bytes)
    }

    priv fn recv_uefi(s: RawHandle, @inout buf: [u8;]) panic(NetError!) -> usize {
        return netefi::recv(s.value, buf)
    }

    priv fn send_to_uefi(s: RawHandle, bytes: [const u8;], const to: OsAddr) panic(NetError!) -> usize {
        return netefi::send_to(s.value, bytes, to.bytes())
    }

    priv fn recv_from_uefi(s: RawHandle, @inout buf: [u8;], @inout from: OsAddr) panic(NetError!) -> usize {
        var   n:  usize = 0
        const got       = netefi::recv_from(s.value, buf, from.space(), &n)
        from.set_size(n)
        return got
    }

    priv fn local_addr_uefi(s: RawHandle, @inout addr: OsAddr) panic(NetError!) {
        addr.set_size(netefi::local_addr(s.value, addr.space()))
    }

    priv fn peer_addr_uefi(s: RawHandle, @inout addr: OsAddr) panic(NetError!) {
        addr.set_size(netefi::peer_addr(s.value, addr.space()))
    }

    priv fn set_nodelay_uefi(s: RawHandle, on: bool) panic(NetError!) {
        netefi::set_nodelay(s.value, on)
    }

    priv fn nodelay_uefi(s: RawHandle) panic(NetError!) -> bool {
        return netefi::nodelay(s.value)
    }

    priv fn set_reuse_address_uefi(s: RawHandle, on: bool) panic(NetError!) {
        netefi::set_reuse(s.value, on)
    }

    priv fn set_nonblocking_uefi(s: RawHandle, on: bool) panic(NetError!) {
        netefi::set_nonblocking(s.value, on)
    }

    priv fn set_read_timeout_uefi(s: RawHandle, ns: u64?) panic(NetError!) {
        netefi::set_timeout(s.value, ns ?? 0, false)
    }

    priv fn set_write_timeout_uefi(s: RawHandle, ns: u64?) panic(NetError!) {
        netefi::set_timeout(s.value, ns ?? 0, true)
    }

    priv fn set_linger_uefi(s: RawHandle, seconds: u32?) panic(NetError!) {
        if seconds == null {
            netefi::set_linger(s.value, -1)
        } else {
            netefi::set_linger(s.value, seconds ?? 0)
        }
    }

    // An IP literal gives itself with no query; any other name goes to the
    // firmware's DNS services, IPv4 answers first.
    priv fn lookup_uefi(const host: string, port: u16) panic(NetError!) -> [SocketAddr] {
        var   out: [SocketAddr] = []
        const v4?               = Ipv4::parse(host)
        if v4 != null {
            out.push(SocketAddr::V4 { ip: v4 ?? Ipv4 { bits: 0 }, port: port })
            return out
        }

        const v6? = Ipv6::parse(host)
        if v6 != null {
            out.push(
                SocketAddr::V6 { ip: v6 ?? Ipv6 { hi: 0, lo: 0 }, port: port, flow: 0, scope: 0 },
            )

            return out
        }

        var found: [netefi::Addr] = []
        netefi::lookup(OsStr::of(host).bytes(), port, &found)
        for a in found {
            if a.v6 {
                out.push(
                    SocketAddr::V6 {
                        ip:    Ipv6 { hi: a.hi, lo: a.lo },
                        port:  a.port,
                        flow:  0,
                        scope: a.scope,
                    },
                )
            } else {
                out.push(
                    SocketAddr::V4 { ip: Ipv4 { bits: a.lo as u32 }, port: a.port },
                )
            }
        }

        return out
    }
}
