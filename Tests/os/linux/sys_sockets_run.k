// Sockets through os::linux on the host: a unix pair passing a
// descriptor (SCM_RIGHTS), datagram batches, and TCP over loopback. Each
// check returns its own exit code; refused and bad-descriptor errors too.

eval if defined!(__linux__) {
    import os::linux::misc as linux_misc
    import os::linux::socket as linux_socket
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::misc as posix_misc
    import os::posix::socket as posix_socket
    import os::posix::types as posix_types
}
fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn pass_fd() unsafe -> i32 {
    var sv: [i32; 2]
    if linux_sys::socketpair(posix_socket::AF_UNIX, posix_misc::SOCK_STREAM | linux_misc::SOCK_CLOEXEC, 0, &sv[0] as unsafe *i32) != 0 { return 10 }
    var payload: [u8; 1]
    payload[0] = 33
    var iov: posix_types::IoVec
    iov.iov_base = &payload[0] as unsafe *void
    iov.iov_len = 1
    var ctl: [u64; 8]
    var msg: posix_types::MsgHdr
    msg.msg_iov = &iov as unsafe *posix_types::IoVec
    msg.msg_iovlen = 1
    msg.msg_control = &ctl[0] as unsafe *void
    msg.msg_controllen = posix_types::cmsg_space(4)
    var unsafe *cm = posix_types::cmsg_firsthdr(&msg as unsafe *posix_types::MsgHdr)
    if cm == &null { return 11 }
    cm->cmsg_level = posix_socket::SOL_SOCKET
    cm->cmsg_type = posix_socket::SCM_RIGHTS
    cm->cmsg_len = posix_types::cmsg_len(4)
    var unsafe *slot = posix_types::cmsg_data(cm) as unsafe *i32
    *slot = sv[0]
    if linux_sys::sendmsg(sv[1], &msg as unsafe *const posix_types::MsgHdr, 0) != 1 { return 12 }

    var got: [u8; 1]
    var riov: posix_types::IoVec
    riov.iov_base = &got[0] as unsafe *void
    riov.iov_len = 1
    var rctl: [u64; 8]
    var rmsg: posix_types::MsgHdr
    rmsg.msg_iov = &riov as unsafe *posix_types::IoVec
    rmsg.msg_iovlen = 1
    rmsg.msg_control = &rctl[0] as unsafe *void
    rmsg.msg_controllen = posix_types::cmsg_space(4)
    if linux_sys::recvmsg(sv[0], &rmsg as unsafe *posix_types::MsgHdr, linux_socket::MSG_CMSG_CLOEXEC) != 1 { return 13 }
    if got[0] != 33 { return 14 }
    var unsafe *rcm = posix_types::cmsg_firsthdr(&rmsg as unsafe *posix_types::MsgHdr)
    if rcm == &null || rcm->cmsg_type != posix_socket::SCM_RIGHTS { return 15 }
    var passed = *(posix_types::cmsg_data(rcm) as unsafe *i32)
    if passed < 0 || passed == sv[0] { return 16 }
    linux_sys::close(passed)
    if linux_sys::shutdown(sv[0], posix_socket::SHUT_RDWR) != 0 { return 17 }
    linux_sys::close(sv[0])
    linux_sys::close(sv[1])
    return 0
}

fn batches() unsafe -> i32 {
    var sv: [i32; 2]
    if linux_sys::socketpair(posix_socket::AF_UNIX, posix_misc::SOCK_DGRAM | linux_misc::SOCK_CLOEXEC, 0, &sv[0] as unsafe *i32) != 0 { return 20 }
    var data: [u8; 2]
    var iov: [posix_types::IoVec; 2]
    var msgs: [linux_types::MMsgHdr; 2]
    var i = 0
    while i < 2 {
        data[i] = (65 + i) as u8
        iov[i].iov_base = &data[i] as unsafe *void
        iov[i].iov_len = 1
        msgs[i].msg_hdr.msg_iov = &iov[i] as unsafe *posix_types::IoVec
        msgs[i].msg_hdr.msg_iovlen = 1
        i = i + 1
    }
    if linux_sys::sendmmsg(sv[1], &msgs[0] as unsafe *linux_types::MMsgHdr, 2, 0) != 2 { return 21 }
    var back: [u8; 2]
    var riov: [posix_types::IoVec; 2]
    var rmsgs: [linux_types::MMsgHdr; 2]
    i = 0
    while i < 2 {
        riov[i].iov_base = &back[i] as unsafe *void
        riov[i].iov_len = 1
        rmsgs[i].msg_hdr.msg_iov = &riov[i] as unsafe *posix_types::IoVec
        rmsgs[i].msg_hdr.msg_iovlen = 1
        i = i + 1
    }
    if linux_sys::recvmmsg(sv[0], &rmsgs[0] as unsafe *linux_types::MMsgHdr, 2, 0, &null) != 2 { return 22 }
    if back[0] != 65 || back[1] != 66 { return 23 }
    linux_sys::close(sv[0])
    linux_sys::close(sv[1])
    return 0
}

fn tcp() unsafe -> i32 {
    var ls = linux_sys::socket(posix_socket::AF_INET, posix_misc::SOCK_STREAM | linux_misc::SOCK_CLOEXEC, 0) as i32
    if ls < 0 { return 30 }
    var on: i32 = 1
    if linux_sys::setsockopt(ls, posix_socket::SOL_SOCKET, posix_socket::SO_REUSEADDR, &on as unsafe *const void, 4) != 0 { return 31 }
    var v: i32 = 0
    var vlen: u32 = 4
    if linux_sys::getsockopt(ls, posix_socket::SOL_SOCKET, posix_socket::SO_REUSEADDR, &v as unsafe *void, &vlen as unsafe *u32) != 0 || v == 0 { return 32 }
    var sa: posix_types::SockAddrIn
    sa.sin_family = posix_socket::AF_INET as u16
    sa.sin_addr.s_addr = 0x0100007f   // 127.0.0.1, network order on little-endian
    if linux_sys::bind(ls, &sa as unsafe *const posix_types::SockAddr, sizeof posix_types::SockAddrIn as u32) != 0 { return 33 }
    if linux_sys::listen(ls, 4) != 0 { return 34 }
    var bound: posix_types::SockAddrIn
    var blen: u32 = sizeof posix_types::SockAddrIn as u32
    if linux_sys::getsockname(ls, &bound as unsafe *posix_types::SockAddr, &blen as unsafe *u32) != 0 || bound.sin_port == 0 { return 35 }

    var cs = linux_sys::socket(posix_socket::AF_INET, posix_misc::SOCK_STREAM | linux_misc::SOCK_CLOEXEC, 0) as i32
    if linux_sys::connect(cs, &bound as unsafe *const posix_types::SockAddr, blen) != 0 { return 36 }
    var peer: posix_types::SockAddrIn
    var plen: u32 = sizeof posix_types::SockAddrIn as u32
    var as_ = linux_sys::accept4(ls, &peer as unsafe *posix_types::SockAddr, &plen as unsafe *u32, linux_misc::SOCK_CLOEXEC) as i32
    if as_ < 0 { return 37 }
    if linux_sys::getpeername(cs, &peer as unsafe *posix_types::SockAddr, &plen as unsafe *u32) != 0 { return 38 }
    if linux_sys::sendto(cs, "ping".data() as unsafe *const void, 4, 0, &null, 0) != 4 { return 39 }
    var buf: [u8; 8]
    if linux_sys::recvfrom(as_, &buf[0] as unsafe *void, 8, 0, &null, &null) != 4 { return 40 }
    if buf[0] != 112 { return 41 }
    linux_sys::close(as_)
    linux_sys::close(cs)

    // a port nobody listens on any more
    linux_sys::close(ls)
    var cs2 = linux_sys::socket(posix_socket::AF_INET, posix_misc::SOCK_STREAM | linux_misc::SOCK_CLOEXEC, 0) as i32
    if !eq(linux_sys::connect(cs2, &bound as unsafe *const posix_types::SockAddr, blen), posix_errno::ECONNREFUSED) { return 42 }
    linux_sys::close(cs2)
    if !eq(linux_sys::listen(-1, 1), posix_errno::EBADF) { return 43 }
    return 0
}

fn main() -> i32 {
    var r = unsafe pass_fd()
    if r != 0 { return r }
    r = unsafe batches()
    if r != 0 { return r }
    return unsafe tcp()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
