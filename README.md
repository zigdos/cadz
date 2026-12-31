# CADZ

Computer-aided design software for making parts and assemblies, designing mechanisms and machines.
Open a STEP file or a mesh, sketch on it, shape it, drill it, put parts together, save. Written in Zig 0.14, with
[OpenCASCADE](https://dev.opencascade.org) for the geometry, for Linux, Windows, macOS, ZDOS, and web browsers.

[Live web version](https://cadzdos.pages.dev)

<p align="center"><img src="docs/images/cadz.png" width="640" height="400" alt="A gear with its connectors in CADZ"></p>

## Formats

| Format                       |  Open |  Save |
| ---------------------------- |  :-:  |  :-:  |
| CADZ `.cadz`                 |  [•]  |  [•]  |
| STEP `.step`, `.stp`, `.p21` |  [•]  |  [•]  |
| STL `.stl`                   |  [•]  |  [•]  |
| glTF 2 `.glb`                |  [•]  |  [•]  |
| glTF 2 `.gltf`               |  [•]  |   -   |
| Wavefront `.obj`             |  [•]  |  [•]  |
| DirectX `.x`                 |  [•]  |  [•]  |
| 3D Studio `.3ds`             |  [•]  |   -   |
| DXF `.dxf`                   |  [•]  |  [•]  |
| SVG `.svg`                   |   -   |  [•]  |

Only `.cadz` keeps every step editable. DXF opens into a sketch. DXF and SVG save a sketch, the outline of a face, or
the view.

## Build

It needs Zig 0.14, `../basicz` (its window, input, and font code), `../3Dvizor` (its mesh formats), and the sources of OCCT 8 in
`$ZDOS_PORTS_SRC/OCCT`. OCCT is built once for each system, in about 10 minutes:

    ./occt.sh                      # the current system
    ./occt.sh x86_64-windows-gnu   # also aarch64-windows-gnu, x86-windows-gnu, aarch64-macos.11.0,
                                   # x86_64-macos.11.0, aarch64-linux-gnu.2.28, riscv64-linux-gnu.2.28
    ./occt.sh zdos-x86_64          # also zdos-arm64, zdos-riscv64, zdos-x86; needs ../zdos
    ./occt.sh wasm32-wasi          # for browsers

    zig build                      every system that has its OCCT, into build/
    zig build native               only the current system: build/cadz
    zig build linux                or windows, mac, zdos: one system
    zig build web                  for browsers; web-run also serves it at http://localhost:8080
    zig build run -- part.step
    zig build dist                 packages of every system but the web, the OCCT source, and SHA256SUMS, into dist/
                                   (needs tar, gzip, zip, and sha256sum)
    ./install-linux.sh             installs it for the current user, in the menu with its icon; remove uninstalls it
    ./install-zdos.sh              CADZ.APP into the next ZDOS image, with its icon
                                   (only for some: ./install-zdos.sh x86_64 metal-arm64)

The Linux app is `build/{arch}-linux/cadz`, where `{arch}` is `x86_64`, `aarch64`, or `riscv64`.

The Windows app is `build/{arch}-windows/cadz.exe`, where `{arch}` is `x86_64`, `aarch64`, or `x86`.

The macOS app is `build/{arch}-macos/CADZ.app`, with `cadz` beside it for the terminal, where `{arch}` is `x86_64` or `aarch64`.

The ZDOS app is `build/{arch}-zdos/CADZ.APP`, where `{arch}` is `x86_64`, `aarch64`, `riscv64`, or `x86`.

The web app is the folder `build/web/`.

Each is a single file, with nothing to install, but the web one, a folder. The icon is in `icon/`; `make.py` there draws
it again if it is changed.

### On the web

Put what is in `build/web/` on any static host. It needs https and the two headers in `_headers`. Cloudflare Pages and
Netlify read that file by themselves; elsewhere set them in the server. `cadz.bin` is the program, compressed with gzip and unpacked by the page.

### BSD

Build it on the BSD itself: `./occt.sh`, then `zig build native`. Zig 0.14 has no BSD system libraries to do it
from elsewhere. The BSD version is untested.

### Test

    zig build test
    CADZ_COLORED=part.step zig build test      # a part in one color: is it kept?
    CADZ_PARTS=folder zig build test           # also drills and cuts every STEP file there
    CADZ_ASSEMBLY=file.step zig build test     # opens an assembly, saves it, exports it
    build/cadz --play tests/block.play         # clicks and keys, without a window

[tests/README.md](tests/README.md) explains the plays. In one, `monkey 7 100` does 100 random things, the same for
the same number.

## Use

See [docs/index.html](docs/index.html). The builds have the docs beside the app.