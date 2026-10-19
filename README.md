# tiny-lab

A collection of tiny Zig projects. Requires Zig 0.17.0.

## Usage

```sh
zig fmt .
zig build                                    # Build and install all projects
zig build test                               # Test all projects and the shared library
zig build tiny_renderer                      # Build and install one project
zig build run-tiny_renderer                   # Generate data/image.tga from a pixel array
zig build test-tiny_renderer                 # Test one project and the shared library
```

Standard options such as `-Doptimize=ReleaseFast` and `-Dtarget=...` apply to
all projects.
