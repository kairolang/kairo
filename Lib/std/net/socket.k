/// --- The Kairo Project ------------------------- Lib/std/net/socket.k --- ///
///
///   The `std::net::socket` module: the kairo socket API, for TCP and UDP networking.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///



import module::addr::SocketAddr
import sys::error::*
import sys::net
import sys::net::OsAddr
/// Which direction `TcpStream::shutdown` ends: `Read`, `Write` or `Both`.
/// Re-exported because a caller cannot name the argument otherwise.
pub import sys::net::Shutdown

// Every endpoint here holds a `sys::net::Socket`, which closes itself when it
// goes (its `op finally`), so no type below writes a destructor: a std socket
// closes because its member does. What each one does add is the consuming
// `close`, which reports the error that member swallows , and the role:
// a listener accepts and does not send, a stream sends and does not accept, a
// datagram socket does neither. One class per role is what keeps `op in` on the
// listener only, and `send_to` on the datagram socket only.

/// The family a `SocketAddr` needs a socket to speak.
priv fn family_of(const a: SocketAddr) -> net::Family {
    if a.is_v4() {
        return net::Family::V4
    }

    return net::Family::V6
}

/// The `SocketAddr` an `OsAddr` holds. Every socket in this module is IP, so a
/// null here means the OS handed back an address of a family std did not ask
/// for; that is not a caller's bug and not a crash, so it raises.
priv fn ip_of(const o: OsAddr) panic(NetError!) -> SocketAddr {
    const a? = net::ip(o)
    if !a? {
        raise_io(IoError { kind: ErrorKind::InvalidInput })
    }

    return unwrap!(a)
}

/// --------------------------- TCP LISTENER ------------------------------ ///

/// A socket that accepts incoming TCP connections.
///
/// Move-only: a listener has one owner, and closes when that owner goes. Bind
/// one with `bind`, take connections with `accept` or by iterating it.
///
///   \example
///   ```kairo
///   import std::net::socket
///   import std::net::addr::SocketAddr
///
/// fn serve() panic(NetError!) {
///     var l = socket::TcpListener::bind(SocketAddr::any_v4(8080), 128)
///     for var s in l {
///         handle(&s)
///     }
/// }
/// ```
pub class TcpListener {
    priv var _sock: net::Socket

    priv fn TcpListener(self, @move s: net::Socket) {
        self._sock = s
    }

    /// Takes the listener from `other`, which is left empty.
    @move
    pub fn TcpListener(self, other: Self) {
        self._sock = other._sock
    }
}

extend TcpListener {
    /// A listener bound to `at`, accepting connections.
    ///
    /// `SO_REUSEADDR` is set before the bind, so a port a closed connection
    /// still holds is taken anyway (it does nothing on Windows and wasip2,
    /// where a bind after a close already works). Port 0 asks the OS to
    /// choose one; `local_addr` then reports what it chose.
    ///
    /// ### Parameters
    /// - `at`: the local address to answer on
    /// - `backlog`: how many connections may wait unaccepted; the OS may cap it
    pub static fn bind(const at: SocketAddr, backlog: i32) panic(NetError!) -> TcpListener {
        var s = net::open(family_of(at), net::Kind::Stream)
        net::set_reuse_address(s.raw(), true)
        net::bind(s.raw(), OsAddr::of(at))
        net::listen(s.raw(), backlog)
        return TcpListener(s)
    }

    /// The next incoming connection and the address it came from. Waits until
    /// one arrives.
    pub fn accept(self) panic(NetError!) -> (TcpStream, SocketAddr) {
        var peer: OsAddr
        var s            = net::accept(self._sock.raw(), &peer)
        return (TcpStream(s), ip_of(peer))
    }

    /// The address the listener is bound to, with the port the OS chose when
    /// `bind` was given 0.
    pub fn local_addr(const self) panic(NetError!) -> SocketAddr {
        var a: OsAddr
        net::local_addr(self._sock.raw(), &a)
        return ip_of(a)
    }

    /// Every incoming connection, in the order they arrive. The walk does not
    /// end on its own: it yields until the listener is closed or the loop
    /// leaves 
    pub fn op in (self) panic(NetError!) -> yield TcpStream {
        while true {
            var (s, a) = self.accept()
            yield s
        }
    }

    /// Whether small writes on accepted connections go out at once, instead of
    /// being gathered (TCP_NODELAY). Set before `accept`; a connection takes
    /// the value the listener had when it arrived.
    pub fn set_nodelay(self, on: bool) panic(NetError!) {
        net::set_nodelay(self._sock.raw(), on)
    }

    /// Closes the listener and reports what the OS said. Dropping one closes it
    /// too, but ignores the answer.
    pub fn close(self) panic(NetError!) {
        net::close(self._sock)
    }
}

/// ---------------------------- TCP STREAM ------------------------------- ///

/// A connected TCP byte stream.
///
/// Move-only, and closes when its owner goes. `read` and `write` are the whole
/// of the data surface: both are short on a socket, so a caller that needs
/// every byte out calls `write_all`.
pub class TcpStream {
    priv var _sock: net::Socket

    priv fn TcpStream(self, @move s: net::Socket) {
        self._sock = s
    }

    /// Takes the stream from `other`, which is left empty.
    @move
    pub fn TcpStream(self, other: Self) {
        self._sock = other._sock
    }
}

extend TcpStream {
    /// A stream connected to `to`. Waits for the handshake; raises
    /// `ConnectionRefused` when nothing listens there, `TimedOut` when the
    /// peer never answers.
    pub static fn connect(const to: SocketAddr) panic(NetError!) -> TcpStream {
        var s = net::open(family_of(to), net::Kind::Stream)
        net::connect(s.raw(), OsAddr::of(to))
        return TcpStream(s)
    }

    /// Reads into `buf` and gives how many bytes arrived. 0 means the peer shut
    /// its sending side down and no more will come.
    ///
    /// ### Parameters
    /// - `buf`: where the bytes go; a short read fills only its first part
    pub fn read(self, @inout buf: [u8;]) panic(NetError!) -> usize {
        return net::recv(self._sock.raw(), &buf)
    }

    /// Writes `bytes` and gives how many went. A write is short on a socket:
    /// the count can be less than `bytes.size()`.
    pub fn write(self, bytes: [const u8;]) panic(NetError!) -> usize {
        return net::send(self._sock.raw(), bytes)
    }

    /// Writes every byte of `bytes`, looping over short writes. Raises
    /// `IoError` with kind `BrokenPipe` when the peer is gone.
    pub fn write_all(self, bytes: [const u8;]) panic(NetError!) {
        var off: usize = 0
        while off < bytes.size() {
            const w = net::send(self._sock.raw(), bytes[off..])
            if w == 0 {
                raise_io(IoError { kind: ErrorKind::BrokenPipe })
            }

            off += w
        }
    }

    /// The address of the other end.
    pub fn peer_addr(const self) panic(NetError!) -> SocketAddr {
        var a: OsAddr
        net::peer_addr(self._sock.raw(), &a)
        return ip_of(a)
    }

    /// The address of this end.
    pub fn local_addr(const self) panic(NetError!) -> SocketAddr {
        var a: OsAddr
        net::local_addr(self._sock.raw(), &a)
        return ip_of(a)
    }

    /// Ends one or both directions without closing the socket. After
    /// `Shutdown::Write` the peer reads 0; a write here then raises `IoError`
    /// with kind `BrokenPipe` rather than ending the program by signal.
    pub fn shutdown(self, how: net::Shutdown) panic(NetError!) {
        net::shutdown(self._sock.raw(), how)
    }

    /// Sends small writes at once instead of gathering them (TCP_NODELAY).
    pub fn set_nodelay(self, on: bool) panic(NetError!) {
        net::set_nodelay(self._sock.raw(), on)
    }

    /// Whether small writes go at once.
    pub fn nodelay(const self) panic(NetError!) -> bool {
        return net::nodelay(self._sock.raw())
    }

    /// How long a `read` may wait, in nanoseconds; null: no limit. A read that
    /// waits that long raises `TimedOut`.
    pub fn set_read_timeout(self, ns: u64?) panic(NetError!) {
        net::set_read_timeout(self._sock.raw(), ns)
    }

    /// How long a `write` may wait; as `set_read_timeout`.
    pub fn set_write_timeout(self, ns: u64?) panic(NetError!) {
        net::set_write_timeout(self._sock.raw(), ns)
    }

    /// What `close` does with data not yet sent: with `seconds`, wait up to
    /// that long (0 drops it and resets the connection); null: the default,
    /// close at once and send the rest in the background.
    pub fn set_linger(self, seconds: u32?) panic(NetError!) {
        net::set_linger(self._sock.raw(), seconds)
    }

    /// Closes the stream and reports what the OS said. Dropping one closes it
    /// too, but ignores the answer.
    pub fn close(self) panic(NetError!) {
        net::close(self._sock)
    }
}

/// ---------------------------- UDP SOCKET ------------------------------- ///

/// A UDP socket: separate messages, each sent and received whole.
///
/// Move-only, and closes when its owner goes. A datagram socket has no
/// connection, so `send_to` and `recv_from` carry the address with every
/// message; `connect` fixes a default peer so `send` and `read` can be used
/// instead, and makes the socket raise `ConnectionRefused` when a message
/// comes back undeliverable.
pub class UdpSocket {
    priv var _sock: net::Socket

    priv fn UdpSocket(self, @move s: net::Socket) {
        self._sock = s
    }

    /// Takes the socket from `other`, which is left empty.
    @move
    pub fn UdpSocket(self, other: Self) {
        self._sock = other._sock
    }
}

extend UdpSocket {
    /// A datagram socket bound to `at`. Port 0 asks the OS to choose;
    /// `local_addr` then reports what it chose.
    pub static fn bind(const at: SocketAddr) panic(NetError!) -> UdpSocket {
        var s = net::open(family_of(at), net::Kind::Datagram)
        net::set_reuse_address(s.raw(), true)
        net::bind(s.raw(), OsAddr::of(at))
        return UdpSocket(s)
    }

    /// Sends `bytes` as one message to `to`, and gives how many bytes went. A
    /// datagram goes whole or not at all, so the count is `bytes.size()` on
    /// every send that does not raise.
    pub fn send_to(self, bytes: [const u8;], const to: SocketAddr) panic(NetError!) -> usize {
        return net::send_to(self._sock.raw(), bytes, OsAddr::of(to))
    }

    /// Receives one message into `buf` and gives its size and where it came
    /// from. A message longer than `buf` is truncated and the rest is lost:
    /// that is UDP, not an error.
    pub fn recv_from(self, @inout buf: [u8;]) panic(NetError!) -> (usize, SocketAddr) {
        var   from: OsAddr
        const n            = net::recv_from(self._sock.raw(), &buf, &from)
        return (n, ip_of(from))
    }

    /// Fixes the peer that `send` writes to and `read` accepts messages from.
    /// Sends no packet: UDP has no handshake.
    pub fn connect(self, const to: SocketAddr) panic(NetError!) {
        net::connect(self._sock.raw(), OsAddr::of(to))
    }

    /// Sends one message to the peer `connect` fixed.
    pub fn send(self, bytes: [const u8;]) panic(NetError!) -> usize {
        return net::send(self._sock.raw(), bytes)
    }

    /// Receives one message from the peer `connect` fixed.
    pub fn read(self, @inout buf: [u8;]) panic(NetError!) -> usize {
        return net::recv(self._sock.raw(), &buf)
    }

    /// The address the socket is bound to.
    pub fn local_addr(const self) panic(NetError!) -> SocketAddr {
        var a: OsAddr
        net::local_addr(self._sock.raw(), &a)
        return ip_of(a)
    }

    /// How long a receive may wait, in nanoseconds; null: no limit.
    pub fn set_read_timeout(self, ns: u64?) panic(NetError!) {
        net::set_read_timeout(self._sock.raw(), ns)
    }

    /// How long a send may wait; as `set_read_timeout`.
    pub fn set_write_timeout(self, ns: u64?) panic(NetError!) {
        net::set_write_timeout(self._sock.raw(), ns)
    }

    /// Closes the socket and reports what the OS said. Dropping one closes it
    /// too, but ignores the answer.
    pub fn close(self) panic(NetError!) {
        net::close(self._sock)
    }
}

/// ------------------------------ LOOKUP --------------------------------- ///

/// Whether the host has a network stack at all. The one run-time question in
/// this module: everything else that a target lacks is `@unavailable` at
/// compile time. On UEFI a firmware with no stack gives false.
pub fn ready() -> bool {
    return net::ready()
}
