#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Run on a Linux host with the same architecture as the target system.
set -eu
cd "$(dirname "$0")"
arch=$(uname -m)
target="$arch-unknown-linux-musl"
name="netwatch-collector-linux-$arch"

cargo build --locked --release --target "$target" --target-dir target
dist="$PWD/target/dist"
mkdir -p "$dist"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
install -d -m755 "$stage/$name"
install -m755 "target/$target/release/netwatch-collector" "$stage/$name/"
install -m644 netwatch-collector@.socket netwatch-collector@.service README.md ../LICENSE "$stage/$name/"
tar --owner=0 --group=0 --numeric-owner -czf "$dist/$name.tar.gz" -C "$stage" "$name"
(cd "$dist" && sha256sum "$name.tar.gz" > "$name.tar.gz.sha256")
