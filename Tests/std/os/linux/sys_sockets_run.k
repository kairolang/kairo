// Sockets through std::os::linux::sys on the host: a unix pair passing a
// descriptor (SCM_RIGHTS), datagram batches, and TCP over loopback. Each
// check returns its own exit code; refused and bad-descriptor errors too.

import std::os::linux::sys as k

fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn pass_fd() unsafe -> i32 {
    var sv: [i32; 2]
    if k::socketpair(k::AF_UNIX, k::SOCK_STREAM | k::SOCK_CLOEXEC, 0, &sv[0] as unsafe *i32) != 0 { return 10 }
    var payload: [u8; 1]
    payload[0] = 33
    var iov: k::IoVec
    iov.iov_base = &payload[0] as unsafe *void
    iov.iov_len = 1
    var ctl: [u64; 8]
    var msg: k::MsgHdr
    msg.msg_iov = &iov as unsafe *k::IoVec
    msg.msg_iovlen = 1
    msg.msg_control = &ctl[0] as unsafe *void
    msg.msg_controllen = k::cmsg_space(4)
    var unsafe *cm = k::cmsg_firsthdr(&msg as unsafe *k::MsgHdr)
    if cm == &null { return 11 }
    cm->cmsg_level = k::SOL_SOCKET
    cm->cmsg_type = k::SCM_RIGHTS
    cm->cmsg_len = k::cmsg_len(4)
    var unsafe *slot = k::cmsg_data(cm) as unsafe *i32
    *slot = sv[0]
    if k::sendmsg(sv[1], &msg as unsafe *const k::MsgHdr, 0) != 1 { return 12 }

    var got: [u8; 1]
    var riov: k::IoVec
    riov.iov_base = &got[0] as unsafe *void
    riov.iov_len = 1
    var rctl: [u64; 8]
    var rmsg: k::MsgHdr
    rmsg.msg_iov = &riov as unsafe *k::IoVec
    rmsg.msg_iovlen = 1
    rmsg.msg_control = &rctl[0] as unsafe *void
    rmsg.msg_controllen = k::cmsg_space(4)
    if k::recvmsg(sv[0], &rmsg as unsafe *k::MsgHdr, k::MSG_CMSG_CLOEXEC) != 1 { return 13 }
    if got[0] != 33 { return 14 }
    var unsafe *rcm = k::cmsg_firsthdr(&rmsg as unsafe *k::MsgHdr)
    if rcm == &null || rcm->cmsg_type != k::SCM_RIGHTS { return 15 }
    var passed = *(k::cmsg_data(rcm) as unsafe *i32)
    if passed < 0 || passed == sv[0] { return 16 }
    k::close(passed)
    if k::shutdown(sv[0], k::SHUT_RDWR) != 0 { return 17 }
    k::close(sv[0])
    k::close(sv[1])
    return 0
}

fn batches() unsafe -> i32 {
    var sv: [i32; 2]
    if k::socketpair(k::AF_UNIX, k::SOCK_DGRAM | k::SOCK_CLOEXEC, 0, &sv[0] as unsafe *i32) != 0 { return 20 }
    var data: [u8; 2]
    var iov: [k::IoVec; 2]
    var msgs: [k::MMsgHdr; 2]
    var i = 0
    while i < 2 {
        data[i] = (65 + i) as u8
        iov[i].iov_base = &data[i] as unsafe *void
        iov[i].iov_len = 1
        msgs[i].msg_hdr.msg_iov = &iov[i] as unsafe *k::IoVec
        msgs[i].msg_hdr.msg_iovlen = 1
        i = i + 1
    }
    if k::sendmmsg(sv[1], &msgs[0] as unsafe *k::MMsgHdr, 2, 0) != 2 { return 21 }
    var back: [u8; 2]
    var riov: [k::IoVec; 2]
    var rmsgs: [k::MMsgHdr; 2]
    i = 0
    while i < 2 {
        riov[i].iov_base = &back[i] as unsafe *void
        riov[i].iov_len = 1
        rmsgs[i].msg_hdr.msg_iov = &riov[i] as unsafe *k::IoVec
        rmsgs[i].msg_hdr.msg_iovlen = 1
        i = i + 1
    }
    if k::recvmmsg(sv[0], &rmsgs[0] as unsafe *k::MMsgHdr, 2, 0, &null) != 2 { return 22 }
    if back[0] != 65 || back[1] != 66 { return 23 }
    k::close(sv[0])
    k::close(sv[1])
    return 0
}

fn tcp() unsafe -> i32 {
    var ls = k::socket(k::AF_INET, k::SOCK_STREAM | k::SOCK_CLOEXEC, 0) as i32
    if ls < 0 { return 30 }
    var on: i32 = 1
    if k::setsockopt(ls, k::SOL_SOCKET, k::SO_REUSEADDR, &on as unsafe *const void, 4) != 0 { return 31 }
    var v: i32 = 0
    var vlen: u32 = 4
    if k::getsockopt(ls, k::SOL_SOCKET, k::SO_REUSEADDR, &v as unsafe *void, &vlen as unsafe *u32) != 0 || v == 0 { return 32 }
    var sa: k::SockAddrIn
    sa.sin_family = k::AF_INET as u16
    sa.sin_addr.s_addr = 0x0100007f   // 127.0.0.1, network order on little-endian
    if k::bind(ls, &sa as unsafe *const k::SockAddr, sizeof k::SockAddrIn as u32) != 0 { return 33 }
    if k::listen(ls, 4) != 0 { return 34 }
    var bound: k::SockAddrIn
    var blen: u32 = sizeof k::SockAddrIn as u32
    if k::getsockname(ls, &bound as unsafe *k::SockAddr, &blen as unsafe *u32) != 0 || bound.sin_port == 0 { return 35 }

    var cs = k::socket(k::AF_INET, k::SOCK_STREAM | k::SOCK_CLOEXEC, 0) as i32
    if k::connect(cs, &bound as unsafe *const k::SockAddr, blen) != 0 { return 36 }
    var peer: k::SockAddrIn
    var plen: u32 = sizeof k::SockAddrIn as u32
    var as_ = k::accept4(ls, &peer as unsafe *k::SockAddr, &plen as unsafe *u32, k::SOCK_CLOEXEC) as i32
    if as_ < 0 { return 37 }
    if k::getpeername(cs, &peer as unsafe *k::SockAddr, &plen as unsafe *u32) != 0 { return 38 }
    if k::sendto(cs, "ping".data() as unsafe *const void, 4, 0, &null, 0) != 4 { return 39 }
    var buf: [u8; 8]
    if k::recvfrom(as_, &buf[0] as unsafe *void, 8, 0, &null, &null) != 4 { return 40 }
    if buf[0] != 112 { return 41 }
    k::close(as_)
    k::close(cs)

    // a port nobody listens on any more
    k::close(ls)
    var cs2 = k::socket(k::AF_INET, k::SOCK_STREAM | k::SOCK_CLOEXEC, 0) as i32
    if !eq(k::connect(cs2, &bound as unsafe *const k::SockAddr, blen), k::ECONNREFUSED) { return 42 }
    k::close(cs2)
    if !eq(k::listen(-1, 1), k::EBADF) { return 43 }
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
