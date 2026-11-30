#!/usr/bin/env bash
set -euo pipefail

here=$(cd -- "$(dirname -- "$0")" && pwd)
rust_version=1.92.0
wasm_target=wasm32-unknown-unknown
target_dir=${CARGO_TARGET_DIR:-"$here/target"}
cargo_home=${CARGO_HOME:-"$HOME/.cargo"}
destination="$here/../../src/lib/util/print-profile/generated"

if ! command -v rustup >/dev/null 2>&1; then
    echo "Install Rustup from https://rustup.rs/ and rerun npm run build:print-profile-wasm." >&2
    exit 1
fi

# Listing targets directly can auto-install a missing toolchain with Rustup's default profile.
if ! rustup run "$rust_version" rustc --version >/dev/null 2>&1 ||
    ! rustup target list --installed --toolchain "$rust_version" 2>/dev/null | grep -Fxq "$wasm_target"; then
    rustup toolchain install "$rust_version" --profile minimal --target "$wasm_target" --no-self-update
fi

# Rust retains source paths (e.g. panic locations) even in a stripped build.
mkdir -p -- "$cargo_home"
cargo_home=$(cd -- "$cargo_home" && pwd -P)
CARGO_HOME="$cargo_home" CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$cargo_home=/cargo" \
    rustup run "$rust_version" cargo build --manifest-path "$here/Cargo.toml" \
        --locked --release --target "$wasm_target" --target-dir "$target_dir"

mkdir -p -- "$destination"
cp -- "$target_dir/$wasm_target/release/print_profile_krilla.wasm" "$destination/"
