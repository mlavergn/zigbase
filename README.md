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
- **A native app** (`ZigBase`): one window drawn with ziggui, built as a macOS
  `.app`, a Linux executable with a desktop entry, or a Windows program.
- **Tests** for each of them, **API docs** generated from the source, and
  **packages**: a `.dmg` on macOS, `.deb` and `.rpm` on Linux.

## Layout

```
src/   the library     base.zig    the placeholder feature
cli/   a command       client.zig  what the command does
web/   a web console   server.zig  HTTP loop, listen port, browser launch
app/   a native app    window.zig  the window's view tree (ziggui)
```

`build.zig.zon` names and versions the project; `package.zon` says what it is as
a product (the app's name and identifier, the package's summary and license).

## Requirements

- Zig 0.17.1.
- macOS 26.0 or later on Apple silicon, with Xcode's SDK; or Linux; or Windows.
- The sibling checkouts `../ziggui` (the app's UI toolkit), which the first
  build clones if missing, and `../styleguide` (the format and lint rules).
  `make format`, `make lint` and `make validate` need it.

There are no third-party dependencies. The app's SDL3 comes through ziggui and is
fetched only when the app is built.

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
need glibc 2.30 or later. `make help` lists everything else.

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
5. No native app? Remove `app/` and the app's build and Makefile pieces —
   AGENTS.md lists them.

## License

MIT — see `LICENSE`.
