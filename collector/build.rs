// SPDX-License-Identifier: GPL-2.0-or-later
use std::{env, path::PathBuf, process::Command};

fn main() {
    println!("cargo:rerun-if-changed=src/account.bpf.c");
    println!("cargo:rerun-if-env-changed=BPF_CLANG");
    println!("cargo:rerun-if-env-changed=BPF_INCLUDE");
    let mut clang = Command::new(env::var_os("BPF_CLANG").unwrap_or_else(|| "clang".into()));
    let endian = if env::var("CARGO_CFG_TARGET_ENDIAN").unwrap() == "little" {
        "bpfel"
    } else {
        "bpfeb"
    };
    clang.args(["-target", endian, "-O2", "-g", "-Wall", "-Werror"]);
    // Debian/Ubuntu keep asm/types.h in the multiarch include directory.
    if let Ok(out) = Command::new("cc").arg("-print-multiarch").output() {
        let arch = String::from_utf8_lossy(&out.stdout);
        if out.status.success() && !arch.trim().is_empty() {
            clang.arg(format!("-I/usr/include/{}", arch.trim()));
        }
    }
    if let Some(dir) = env::var_os("BPF_INCLUDE") {
        clang.arg("-I").arg(dir);
    }
    let object = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("account.o");
    assert!(clang
        .args(["-c", "src/account.bpf.c", "-o"])
        .arg(object)
        .status()
        .expect("run clang with the BPF backend")
        .success());
}
