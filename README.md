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
zig build run-tiny_can -- /dev/ttyACM0 115200 1
```

Arguments are the serial device, serial baud rate, and optional SPARK device ID
(default 1). The adapter uses 1 Mbit/s CAN. Heartbeat and duty-cycle frames are
sent every 20 ms, starting at zero duty cycle.

Enter a float between `-1` and `1`, then press Enter to change speed. Invalid
input leaves the speed unchanged. Enter `q` or send EOF to send zero duty cycle,
disable the heartbeat, and close the CAN channel. Ctrl+C stops the process but
does not run this shutdown sequence; the motor must rely on its heartbeat
timeout. The primary heartbeat enables all compatible devices on the bus.

### Test SLCAN without hardware

Use `socat` to create two connected virtual serial ports.
Bytes written to one arrive at the other.

In terminal 1, keep this running:

```sh
socat -d -d -x \
  PTY,rawer,link=/tmp/tiny-can-app \
  PTY,rawer,link=/tmp/tiny-can-peer
```

Use `/tmp/tiny-can-app` as the application's serial device instead of `/dev/ttyACM0` (or other serial port).

```sh
zig build run-tiny_can -- /tmp/tiny-can-app 115200 1
```

In another terminal, display frames sent by the application.
Replace each SLCAN `\r` terminator with a newline so each frame appears on its own line:

```sh
tr '\r' '\n' < /tmp/tiny-can-peer
```

In yet another terminal, simulate an adapter version response:

```sh
printf 'V0101\r' > /tmp/tiny-can-peer
```

Or send an extended CAN frame: `STATUS_0` for device 1 with eight zero bytes:

```sh
printf 'T0205B80180000000000000000\r' > /tmp/tiny-can-peer
```

## Resources

### tiny_renderer

My implementation is loosely inspired on [tinyrenderer by Dmitry V. Sokolov](https://haqr.eu/tinyrenderer/), but diverges significantly in its architecture and design choices.
