# tiny-lab

A collection of tiny Zig projects. Requires Zig 0.17.0.

```sh
git submodule update --init --recursive
```

## Usage

```sh
zig fmt .
zig build                                           # Build and install all projects
zig build test                                      # Test all projects and the shared library
zig build tiny_renderer                             # Build and install one project
zig build run-tiny_renderer                         # Run tiny_renderer
zig build run-tiny_renderer -Doptimize=ReleaseFast  # Run in release
```

Standard options such as `-Doptimize=ReleaseFast` and `-Dtarget=...` apply to
all projects.

## Web build

```sh
zig build -Dtarget=wasm32-emscripten -Doptimize=ReleaseFast
python3 -m http.server --directory zig-out/web
```

## tiny-can

```sh
zig build run-tiny_can -- /dev/cu.usbmodem2079395D54581
zig build run-tiny_can -- /dev/ttyACM0 115200 1
```

## Resources

### tiny_renderer

My implementation is loosely inspired on [tinyrenderer by Dmitry V. Sokolov](https://haqr.eu/tinyrenderer/), but diverges significantly in its architecture and design choices.

### tiny_can

My implementation is based on my [willGuimont/CanControl](https://github.com/willGuimont/CanControl) library.

## License

This project is licensed under the [GNU General Public License v3.0](LICENSE), **excluding** the third-party assets and components below:

- `assets/obj/`: **Excluded from the GPL-3.0 license.** These 3D models and textures come from [tinyrenderer](https://github.com/ssloy/tinyrenderer) and remain under their respective authors' terms (see `assets/obj/README.md` and the `readme.txt` file in each model directory).
- `web/fonts/`: IBM Plex Mono, licensed under the [SIL Open Font License 1.1](web/fonts/OFL.txt).
- `src/lib/math/zlm.zig`: Derived from [ziglibs/zlm](https://github.com/ziglibs/zlm), licensed under the MIT License.
- `third_party/REV-Specs`: External git submodule from [REVrobotics/REV-Specs](https://github.com/REVrobotics/REV-Specs).
