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

## Resources

### tiny_renderer

My implementation is loosely inspired on [tinyrenderer by Dmitry V. Sokolov](https://haqr.eu/tinyrenderer/), but diverges significantly in its architecture and design choices.
