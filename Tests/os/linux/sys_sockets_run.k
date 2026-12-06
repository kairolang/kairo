// Sockets through os::linux on the host: a unix pair passing a
// descriptor (SCM_RIGHTS), datagram batches, and TCP over loopback. Each
// check returns its own exit code; refused and bad-descriptor errors too.

import os::*
fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn pass_fd() unsafe -> i32 {
    var sv: [i32; 2]
    if linux::socketpair(linux::AF_UNIX, linux::SOCK_STREAM | linux::SOCK_CLOEXEC, 0, &sv[0] as unsafe *i32) != 0 { return 10 }
    var payload: [u8; 1]
    payload[0] = 33
    var iov: linux::IoVec
    iov.iov_base = &payload[0] as unsafe *void
    iov.iov_len = 1
    var ctl: [u64; 8]
    var msg: linux::MsgHdr
    msg.msg_iov = &iov as unsafe *linux::IoVec
    msg.msg_iovlen = 1
    msg.msg_control = &ctl[0] as unsafe *void
    msg.msg_controllen = linux::cmsg_space(4)
    var unsafe *cm = linux::cmsg_firsthdr(&msg as unsafe *linux::MsgHdr)
    if cm == &null { return 11 }
    cm->cmsg_level = linux::SOL_SOCKET
    cm->cmsg_type = linux::SCM_RIGHTS
    cm->cmsg_len = linux::cmsg_len(4)
    var unsafe *slot = linux::cmsg_data(cm) as unsafe *i32
    *slot = sv[0]
    if linux::sendmsg(sv[1], &msg as unsafe *const linux::MsgHdr, 0) != 1 { return 12 }

    var got: [u8; 1]
    var riov: linux::IoVec
    riov.iov_base = &got[0] as unsafe *void
    riov.iov_len = 1
    var rctl: [u64; 8]
    var rmsg: linux::MsgHdr
    rmsg.msg_iov = &riov as unsafe *linux::IoVec
    rmsg.msg_iovlen = 1
    rmsg.msg_control = &rctl[0] as unsafe *void
    rmsg.msg_controllen = linux::cmsg_space(4)
    if linux::recvmsg(sv[0], &rmsg as unsafe *linux::MsgHdr, linux::MSG_CMSG_CLOEXEC) != 1 { return 13 }
    if got[0] != 33 { return 14 }
    var unsafe *rcm = linux::cmsg_firsthdr(&rmsg as unsafe *linux::MsgHdr)
    if rcm == &null || rcm->cmsg_type != linux::SCM_RIGHTS { return 15 }
    var passed = *(linux::cmsg_data(rcm) as unsafe *i32)
    if passed < 0 || passed == sv[0] { return 16 }
    linux::close(passed)
    if linux::shutdown(sv[0], linux::SHUT_RDWR) != 0 { return 17 }
    linux::close(sv[0])
    linux::close(sv[1])
    return 0
}

fn batches() unsafe -> i32 {
    var sv: [i32; 2]
    if linux::socketpair(linux::AF_UNIX, linux::SOCK_DGRAM | linux::SOCK_CLOEXEC, 0, &sv[0] as unsafe *i32) != 0 { return 20 }
    var data: [u8; 2]
    var iov: [linux::IoVec; 2]
    var msgs: [linux::MMsgHdr; 2]
    var i = 0
    while i < 2 {
        data[i] = (65 + i) as u8
        iov[i].iov_base = &data[i] as unsafe *void
        iov[i].iov_len = 1
        msgs[i].msg_hdr.msg_iov = &iov[i] as unsafe *linux::IoVec
        msgs[i].msg_hdr.msg_iovlen = 1
        i = i + 1
    }
    if linux::sendmmsg(sv[1], &msgs[0] as unsafe *linux::MMsgHdr, 2, 0) != 2 { return 21 }
    var back: [u8; 2]
    var riov: [linux::IoVec; 2]
    var rmsgs: [linux::MMsgHdr; 2]
    i = 0
    while i < 2 {
        riov[i].iov_base = &back[i] as unsafe *void
        riov[i].iov_len = 1
        rmsgs[i].msg_hdr.msg_iov = &riov[i] as unsafe *linux::IoVec
        rmsgs[i].msg_hdr.msg_iovlen = 1
        i = i + 1
    }
    if linux::recvmmsg(sv[0], &rmsgs[0] as unsafe *linux::MMsgHdr, 2, 0, &null) != 2 { return 22 }
    if back[0] != 65 || back[1] != 66 { return 23 }
    linux::close(sv[0])
    linux::close(sv[1])
    return 0
}

fn tcp() unsafe -> i32 {
    var ls = linux::socket(linux::AF_INET, linux::SOCK_STREAM | linux::SOCK_CLOEXEC, 0) as i32
    if ls < 0 { return 30 }
    var on: i32 = 1
    if linux::setsockopt(ls, linux::SOL_SOCKET, linux::SO_REUSEADDR, &on as unsafe *const void, 4) != 0 { return 31 }
    var v: i32 = 0
    var vlen: u32 = 4
    if linux::getsockopt(ls, linux::SOL_SOCKET, linux::SO_REUSEADDR, &v as unsafe *void, &vlen as unsafe *u32) != 0 || v == 0 { return 32 }
    var sa: linux::SockAddrIn
    sa.sin_family = linux::AF_INET as u16
    sa.sin_addr.s_addr = 0x0100007f   // 127.0.0.1, network order on little-endian
    if linux::bind(ls, &sa as unsafe *const linux::SockAddr, sizeof linux::SockAddrIn as u32) != 0 { return 33 }
    if linux::listen(ls, 4) != 0 { return 34 }
    var bound: linux::SockAddrIn
    var blen: u32 = sizeof linux::SockAddrIn as u32
    if linux::getsockname(ls, &bound as unsafe *linux::SockAddr, &blen as unsafe *u32) != 0 || bound.sin_port == 0 { return 35 }

    var cs = linux::socket(linux::AF_INET, linux::SOCK_STREAM | linux::SOCK_CLOEXEC, 0) as i32
    if linux::connect(cs, &bound as unsafe *const linux::SockAddr, blen) != 0 { return 36 }
    var peer: linux::SockAddrIn
    var plen: u32 = sizeof linux::SockAddrIn as u32
    var as_ = linux::accept4(ls, &peer as unsafe *linux::SockAddr, &plen as unsafe *u32, linux::SOCK_CLOEXEC) as i32
    if as_ < 0 { return 37 }
    if linux::getpeername(cs, &peer as unsafe *linux::SockAddr, &plen as unsafe *u32) != 0 { return 38 }
    if linux::sendto(cs, "ping".data() as unsafe *const void, 4, 0, &null, 0) != 4 { return 39 }
    var buf: [u8; 8]
    if linux::recvfrom(as_, &buf[0] as unsafe *void, 8, 0, &null, &null) != 4 { return 40 }
    if buf[0] != 112 { return 41 }
    linux::close(as_)
    linux::close(cs)

    // a port nobody listens on any more
    linux::close(ls)
    var cs2 = linux::socket(linux::AF_INET, linux::SOCK_STREAM | linux::SOCK_CLOEXEC, 0) as i32
    if !eq(linux::connect(cs2, &bound as unsafe *const linux::SockAddr, blen), linux::ECONNREFUSED) { return 42 }
    linux::close(cs2)
    if !eq(linux::listen(-1, 1), linux::EBADF) { return 43 }
    return 0
}

fn main() -> i32 {
    var r = pass_fd()
    if r != 0 { return r }
    r = batches()
    if r != 0 { return r }
    return tcp()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
