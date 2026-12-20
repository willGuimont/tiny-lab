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
zig build <target>                                  # Build and install one target
zig build run-<target>                              # Run one target
zig build run-<target> -Doptimize=ReleaseFast       # Run in release
```

Standard options such as `-Doptimize=ReleaseFast` and `-Dtarget=...` apply to
all targets.

## Targets

### `tiny_renderer`

A CPU software 3D renderer built on a small custom shader pipeline (`zgl`) with frustum
clipping, back-face culling, perspective-correct varying interpolation,
tangent-space normal mapping, Phong shading, and shadow mapping.

![tiny_renderer running in ReleaseFast](docs/tiny_renderer.gif)

```sh
zig build tiny_renderer -Doptimize=ReleaseFast
zig build run-tiny_renderer -Doptimize=ReleaseFast
```

Loosely inspired by [tinyrenderer by Dmitry V. Sokolov](https://haqr.eu/tinyrenderer/), diverging significantly in architecture and design choices.

### `tiny_controller`

An interactive PID controller simulator for a mass-spring-damper plant using.

```sh
zig build tiny_controller
zig build run-tiny_controller
```

### `tiny_can`

An interactive CLI for controlling and inspecting REV Robotics SPARK MAX motor
controllers over an SLCAN.

```sh
zig build tiny_can
zig build run-tiny_can -- /dev/cu.usbmodem2079395D54581
zig build run-tiny_can -- /dev/ttyACM0 115200 1
```

CAN frame codecs and parameter tables in `src/tiny_can/rev/` are generated from
the `third_party/REV-Specs` submodule:

```sh
zig build gen-tiny_can
```

Based on my [willGuimont/CanControl](https://github.com/willGuimont/CanControl) library.

## Web build

Some targets can be compiled to WebAssembly with Emscripten:

```sh
zig build -Dtarget=wasm32-emscripten -Doptimize=ReleaseFast
python3 -m http.server --directory zig-out/web
```

## License

This project is licensed under the [GNU General Public License v3.0](LICENSE), **excluding** the third-party assets and components below:

- `assets/obj/`: **Excluded from the GPL-3.0 license.** These 3D models and textures come from [tinyrenderer](https://github.com/ssloy/tinyrenderer) and remain under their respective authors' terms (see `assets/obj/README.md` and the `readme.txt` file in each model directory).
- `web/fonts/`: IBM Plex Mono, licensed under the [SIL Open Font License 1.1](web/fonts/OFL.txt).
- `src/lib/math/zlm.zig`: Derived from [ziglibs/zlm](https://github.com/ziglibs/zlm), licensed under the MIT License.
- `third_party/REV-Specs`: External git submodule from [REVrobotics/REV-Specs](https://github.com/REVrobotics/REV-Specs).
