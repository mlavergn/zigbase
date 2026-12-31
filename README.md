# Zig Base Template

A starting point for a Zig project — **not a project in its own right.** Clone
it, rename it, and replace the placeholder code; the shape stays.

A fresh clone already builds, tests, runs, serves, packages and installs before
you have written anything. Every part is a placeholder around one feature, a
greeting, so you can see the whole path from library to user before swapping in
your own.

## What you get

- **A library** (`src/`): the module other projects depend on. Only this ships
  to consumers.
- **A CLI** (`zbase`): a command that calls the library.
- **A web console**: a one-page site served locally that calls the library.
- **A native app** (`Zig Base`): one window drawn with ziggui, built as a macOS
  `.app`, a Linux executable with a desktop entry, or a Windows program.
- **Device apps**: the same greeting on Apple TV (`tv/`), iPhone and iPad
  (`phone/`) and Apple Watch (`watch/`), also drawn with ziggui.
- **Tests** for each of them, **API docs** generated from the source, and
  **packages**: a `.dmg` on macOS, `.deb` and `.rpm` on Linux.

## Layout

```
src/   the library     base.zig    the placeholder feature
cli/   a command       client.zig  what the command does
web/   a web console   server.zig  HTTP loop, listen port, browser launch
app/   a native app    window.zig  the window's view tree (ziggui)
tv/    an Apple TV app             window.zig, as in app/
phone/ an iPhone and iPad app      window.zig, as in app/
watch/ an Apple Watch app          window.zig, as in app/
```

`build.zig.zon` names and versions the project; `package.zon` says what it is as
a product (the app's name and identifier, the package's summary and license).

## Requirements

- Zig 0.17.1.
- macOS 26.0 or later on Apple silicon, with Xcode's SDK; or Linux; or Windows.
- The sibling checkout `../ziggui` (the apps' UI toolkit). The build clones it,
  and the siblings it needs, when missing, and fast-forwards any that has no
  local changes; run the build again when it says so.
- The sibling checkout `../styleguide` (the format and lint rules), which you
  clone yourself. `make format`, `make lint` and `make validate` need it.
- For the device apps, a Mac whose Xcode has the tvOS, iOS or watchOS platform.

There are no third-party dependencies. The apps' SDL3 comes through ziggui
and is fetched only when the native, Apple TV or iPhone app is built.

## Use it

```sh
make              # build, format, test, then this platform's app
make validate     # the pre-commit gate: clean, format, lint, build, test
make run          # the CLI; `make run ARGS="Zig"` to greet something else
make demo         # the web console on a random port, opens a browser
make docs         # the API docs, served locally, opens a browser
make app          # the native app, built and opened
make install      # the CLI into ~/.local/bin
make app-install  # the app into ~/Applications (Linux: ~/.local/bin + desktop entry)
make tv           # the Apple TV app, in the Simulator
make phone        # the iPhone and iPad app, in the Simulator
make watch        # the Apple Watch app, in the Simulator
```

### Platforms and packages

```sh
make macos        # the app bundle, zig-out/Zig Base.app (on a Mac)
make linux        # the Linux app, x86_64 and ARM64, under zig-out/<cpu>-linux-gnu
make linux-deb    # .deb and .rpm packages of the CLI, web console and app
make windows      # the Windows app, x86_64 and ARM64, under zig-out/<cpu>-windows
```

Linux and Windows cross-build from any host; `LINUX_ARCHS=aarch64` or
`WINDOWS_ARCHS=x86_64` builds one CPU. Packages are unsigned, and the Linux ones
need glibc 2.30 or later.

The device apps run in the Simulator as built. A real device needs a signing
identity and provisioning profile, which a clone adds.

## Starting a project from it

1. Set `.name`, `.description` and `.version` in `build.zig.zon`, and delete
   `.fingerprint` — `zig build` then tells you the new value to use.
2. Fill in `package.zon`: the package name, the app's name and bundle
   identifier, its entry in `products`, and the summary, maintainer, license
   and homepage.
3. Rename the CLI (`cli_name` in `build.zig`). It must differ from the app's
   names by more than letter case.
4. Replace `src/base.zig` with the real feature and point the CLI, web console
   and app at it.
5. No native app, or no device apps? Remove `app/`, or `tv/`, `phone/` and
   `watch/`, with their build and Makefile pieces — AGENTS.md lists them.

## License

MIT — see `LICENSE`.
