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

## Web build

Build the `tiny_renderer` web page with Emscripten:

```sh
zig build -Dtarget=wasm32-emscripten -Doptimize=ReleaseFast
```

The generated HTML, JavaScript, WebAssembly, and preloaded assets are installed
under `zig-out/web`. Serve the page over HTTP, for example:

```sh
python3 -m http.server --directory zig-out/web
```

Then open `http://localhost:8000/` for the project list, or
`http://localhost:8000/tiny_renderer.html` for the renderer.

## GitHub Pages

1. In the GitHub repository, open **Settings → Pages** and set **Source** to
   **GitHub Actions**.
2. Commit and push the changes to `master`. The **Deploy GitHub Pages** workflow
   builds the web projects with Zig 0.17.0 and publishes `zig-out/web`.
   You can also run it manually from the **Actions** tab.
3. Open <https://willGuimont.github.io/tiny-lab/> after the workflow succeeds.

The home page is `web/index.html`; add a relative link there when adding a
project to the `projects` list in `build.zig`. Generated web files do not need
to be committed.

The renderer uses the Emscripten HTML shell at `web/tiny_renderer.html`.
Check its loading and error handling with `node web/tiny_renderer.test.mjs`.
