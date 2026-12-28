# Third-party files in regions_ext

Files under `vendor/` and `fonts/` are copied byte for byte from the published
packages, never modified. The region catalog page loads no script, stylesheet
or font from a third-party host; only the map tiles still come from
tiles.openfreemap.org.

Each npm tarball was checked against the `dist.integrity` the npm registry
publishes before the files were taken from it, and the page's SRI hashes
(sha384) were compared with the copied bytes. `regions_ui_test.go` checks the
sha256 values below and the page's SRI hashes on every test run.

To update a library: download the new tarball from the npm registry, check its
integrity, copy the file under a new versioned name, update the SRI hash in
`regions_ui.html` and the entry below.

## Alpine.js

- Source: npm `alpinejs`, version 3.14.8, file `package/dist/cdn.min.js`
- npm dist.integrity: `sha512-wT2fuP2DXpGk/jKaglwy7S/IJpm1FD+b7U6zUrhwErjoq5h27S4dxkJEXVvhbdwyPv9U+3OkUuNLkZT4h2Kfrg==`
- File: `vendor/alpinejs-3.14.8.min.js`
- sha256: `b600e363d99d95444db54acbfb2deffec9ae792aa99a09229bcda078e5b55643`
- License: MIT, `vendor/alpinejs-LICENSE.txt` (the npm tarball carries no
  license file; the text is `LICENSE.md` of alpinejs/alpine at tag `v3.14.8`)

## MapLibre GL JS

- Source: npm `maplibre-gl`, version 5.24.0, files `package/dist/maplibre-gl.js`
  and `package/dist/maplibre-gl.css`
- npm dist.integrity: `sha512-ALyFxgtd5R+65UqZ/++lOqwWcC0SNho9c27fYSyLmG7AfnAul2o46F05aDJGPbFU57wos9dgcIySHs0Xe6ia3A==`
- File: `vendor/maplibre-gl-5.24.0.js`, sha256: `45a9b07a9189ce56054c620a947ccf41e291e58c95e9b61533b740aaa65ee5cb`
- File: `vendor/maplibre-gl-5.24.0.css`, sha256: `ab1e70d59ec40465bae7e7030da2f3ccf28133fd502e62bd598eefbadfd7a732`
- License: BSD-3-Clause, `vendor/maplibre-gl-LICENSE.txt` (copied from the
  tarball, including its third-party notices)

## Remix Icon

- Source: npm `remixicon`, version 4.5.0, files `package/fonts/remixicon.css`
  and `package/fonts/remixicon.woff2`
- npm dist.integrity: `sha512-IP/wNQGG3JCigaeFF3DERSTqMIZBlNu1yu8clNGB7wFe7ZN/ueKMplFHL5uEbnGpCzqfY6MlxIYn2vRzub+5cQ==`
- File: `vendor/remixicon-4.5.0/remixicon.css`, sha256: `e9a8e593fedefb85b1ad193068d984565a6c6e9ff3e4d1dc5708230e14aab338`
- File: `vendor/remixicon-4.5.0/remixicon.woff2`, sha256: `ec86084d77574ecad2c6674a6c989040db918c3fc0a9f02a53cb75ccea474139`
- The stylesheet also names `.eot`, `.woff`, `.ttf` and `.svg` variants. They
  are left out on purpose: every browser that can run the page loads the
  `.woff2` file.
- License: Apache-2.0, `vendor/remixicon-4.5.0/LICENSE.txt` (copied from the
  tarball)

## IBM Plex Sans

- Files: `fonts/ibm-plex-sans-latin-{400,500,600}-normal.woff2`, the same
  files as in `federation_ext/fonts/`
- License: SIL Open Font License 1.1, `fonts/OFL.txt`
