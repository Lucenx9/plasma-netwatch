// SPDX-License-Identifier: GPL-2.0-or-later
use aya::{
    include_bytes_aligned,
    maps::{ArrayOfMaps, HashMap},
    programs::{CgroupAttachMode, CgroupSkb, CgroupSkbAttachType},
    EbpfLoader, Pod,
};
use std::{
    env,
    error::Error,
    fs::File,
    io::{self, Read, Write},
    os::fd::{AsRawFd, FromRawFd},
    os::unix::net::{UnixListener, UnixStream},
    time::Duration,
};

#[repr(C)]
#[derive(Clone, Copy)]
struct Key {
    cgroup: u64,
    family: u32,
    peer: [u8; 16],
    padding: u32,
}
#[repr(C)]
#[derive(Clone, Copy)]
struct Counters {
    rx: u64,
    tx: u64,
}
// Both structs are plain integers, with all padding explicit in the C and Rust layouts.
unsafe impl Pod for Key {}
unsafe impl Pod for Counters {}

fn peer_uid(stream: &UnixStream) -> io::Result<u32> {
    let mut cred: libc::ucred = unsafe { std::mem::zeroed() };
    let mut size = std::mem::size_of_val(&cred) as libc::socklen_t;
    let result = unsafe {
        libc::getsockopt(
            stream.as_raw_fd(),
            libc::SOL_SOCKET,
            libc::SO_PEERCRED,
            (&mut cred as *mut libc::ucred).cast(),
            &mut size,
        )
    };
    if result == -1 {
        Err(io::Error::last_os_error())
    } else {
        Ok(cred.uid)
    }
}

fn main() -> Result<(), Box<dyn Error>> {
    let uid: u32 = env::args()
        .nth(1)
        .ok_or("expected numeric user ID")?
        .parse()?;
    if env::var("LISTEN_PID")?.parse::<u32>()? != std::process::id()
        || env::var("LISTEN_FDS")? != "1"
    {
        return Err("expected one systemd listening socket".into());
    }
    // systemd transfers ownership of one listening socket at fd 3.
    let listener = unsafe { UnixListener::from_raw_fd(3) };
    loop {
        let (client, _) = listener.accept()?;
        if let Err(error) = serve(client, uid) {
            eprintln!("NetWatch accounting session ended: {error}");
        }
        // Release both links immediately. Briefly retain the listener so rapid
        // widget restarts do not exhaust systemd's service start limit.
        let mut fd = libc::pollfd {
            fd: listener.as_raw_fd(),
            events: libc::POLLIN,
            revents: 0,
        };
        let ready = unsafe { libc::poll(&mut fd, 1, 10_000) };
        if ready < 0 {
            return Err(io::Error::last_os_error().into());
        }
        if ready == 0 {
            return Ok(());
        }
    }
}

fn serve(mut client: UnixStream, uid: u32) -> Result<(), Box<dyn Error>> {
    if peer_uid(&client)? != uid {
        return Err("unexpected peer UID".into());
    }
    client.set_read_timeout(Some(Duration::from_secs(30)))?;
    client.set_write_timeout(Some(Duration::from_secs(2)))?;
    let scope = File::open(format!("/sys/fs/cgroup/user.slice/user-{uid}.slice"))?;
    let mut bpf = EbpfLoader::new()
        .override_global("target_uid", &uid, true)
        .load(include_bytes_aligned!(concat!(
            env!("OUT_DIR"),
            "/account.o"
        )))?;
    let mut buckets = [
        HashMap::<_, Key, Counters>::try_from(
            bpf.take_map("first").ok_or("missing first bucket")?,
        )?,
        HashMap::try_from(bpf.take_map("second").ok_or("missing second bucket")?)?,
    ];
    let loss_key = Key {
        cgroup: 0,
        family: 0,
        peer: [0; 16],
        padding: 0,
    };
    let zero = Counters { rx: 0, tx: 0 };
    for bucket in &mut buckets {
        bucket.insert(loss_key, zero, 0)?;
    }
    let mut active = ArrayOfMaps::try_from(bpf.take_map("active").ok_or("missing map selector")?)?;
    let mut current = 0;
    active.set(0, &buckets[current], 0)?;
    for (name, kind) in [
        ("netwatch_rx", CgroupSkbAttachType::Ingress),
        ("netwatch_tx", CgroupSkbAttachType::Egress),
    ] {
        let program: &mut CgroupSkb = bpf
            .program_mut(name)
            .ok_or("missing accounting hook")?
            .try_into()?;
        program.load()?;
        // cgroup BPF links use zero flags and coexist with other links.
        program.attach(&scope, kind, CgroupAttachMode::Single)?;
    }
    let mut request = [0];
    let mut rows = Vec::new();
    loop {
        match client.read(&mut request) {
            Ok(0) => break,
            Ok(_) if request == *b"S" => (),
            Ok(_) => return Err("invalid sample request".into()),
            Err(e)
                if matches!(
                    e.kind(),
                    io::ErrorKind::TimedOut
                        | io::ErrorKind::WouldBlock
                        | io::ErrorKind::ConnectionReset
                ) =>
            {
                break
            }
            Err(e) => return Err(e.into()),
        }
        // Linux's maybe_wait_bpf_programs() waits for an RCU grace period
        // on a userspace BPF_MAP_UPDATE_ELEM for an array-of-maps.
        // The old bucket can now be drained without racing increments or deletions.
        active.set(0, &buckets[1 - current], 0)?;
        let bucket = &mut buckets[current];
        current = 1 - current;
        let incomplete = bucket.get(&loss_key, 0)?.rx != 0;
        rows.clear();
        let keys = bucket.keys().collect::<Result<Vec<_>, _>>()?;
        for key in keys {
            if key.cgroup == 0 {
                continue;
            }
            if !incomplete {
                let counts = bucket.get(&key, 0)?;
                rows.extend(key.cgroup.to_le_bytes());
                rows.extend(key.family.to_le_bytes());
                rows.extend(key.peer);
                rows.extend(counts.rx.to_le_bytes());
                rows.extend(counts.tx.to_le_bytes());
            }
            bucket.remove(&key)?;
        }
        bucket.insert(loss_key, zero, 0)?;
        client.write_all(if incomplete { b"NWL1" } else { b"NWD1" })?;
        client.write_all(&((rows.len() / 44) as u32).to_le_bytes())?;
        client.write_all(&rows)?;
    }
    Ok(())
}
