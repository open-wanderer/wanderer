# Print profile WASM

Install [Rustup](https://rustup.rs/), then run this from `web/` before running
Vite, web checks, or the print route component tests. Run it again after
changing the crate:

```sh
npm run build:print-profile-wasm
```

If the asset is missing, `npm run dev`, `npm run build`, and
`npm run test:integration` point you to this setup command without installing
Rust or building the WASM automatically.

The script installs the pinned Rust **1.92.0** toolchain and
`wasm32-unknown-unknown` target if needed, builds with `Cargo.lock`, and copies
the binary into `web/src/lib/util/print-profile/generated/`. It remaps paths
under `CARGO_HOME` so they don't leak into the WASM or change its checksum.
The binary and the crate's `target/` directory are ignored. To use separate
scratch directories, set `CARGO_HOME` and `CARGO_TARGET_DIR` to absolute paths.
Once the toolchain, target, and locked crates are cached, set
`CARGO_NET_OFFLINE=true` to rebuild offline.

Web CI runs the same command for host checks and tests. The Docker build uses
the same script in a separate Rust stage; it does not use a host-generated
binary. Rust is not needed to run the built app.

The print route sends its own SVG and the original jsPDF bytes (without the
profile) to a lazy browser Worker. Rust only normalizes the SVG with usvg and
renders it with Krilla into a one-page PDF. The Worker embeds that page as a
form using pdf-lib and transfers back the final PDF for direct download. Axis
text uses the existing static IBM Plex Sans Regular TTF (CSS name `IBMPlexSans`,
font family `IBM Plex Sans`, PostScript name `IBMPlexSans-Regular`).

If a deployment adds its own Content Security Policy, the page must be allowed
to start the same-origin Worker. Any policy on the Worker response must allow
its same-origin WASM and font requests and WebAssembly compilation in the
Worker. Wanderer does not set or relax a CSP for this.
