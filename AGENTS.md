# AGENTS.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

`zigbase` is the template other Zig projects are cloned from: a library module, a
CLI that exercises it, a one-page web console, and a native app (`app/`, ziggui).
README.md is the overview; this file is how it is built. It is not a product —
nothing here should grow a feature that a clone would have to delete. Every body
is a placeholder around "Hello World"; a clone replaces them and keeps the shape.

`app/` stays as minimal as `cli/` and `web/`: one window, no icon (`AppBundle`'s
`.icns`/`.png` are null; a clone adds its own), and no menus, settings,
single-instance lock, `--screenshot`, theming or design tokens. `../zigmcp`'s
`app/` is the reference for all of those, and `../styleguide/GUIDESIGN.md` governs
a clone that grows them.

## Architecture

### Sources

- `src/` is the library: `module.zig` (the barrel), `base.zig` (the feature).
  `src/root.zig` exists solely so `zig build docs` has an autodoc root (autodoc
  will not root at `module.zig`) — keep it in step with the barrel.
- `cli/`, `web/`, `app/` are the front ends: each a `main.zig` entry point, a
  `module.zig` barrel, and one file of behavior (`client.zig`, `server.zig`,
  `window.zig`). They import their own barrel as `mod`, never named for its role
  (ZIGSTYLE B.4.b), the library as `zigbase`, and the shared `config` options
  module (`config.app_name`, the window title).

### build.zig

- Behavior lives on `Config` (ZIGSTYLE C.1.a): the free `build` function Zig
  requires fills one `Config` and calls its methods — `checkMacosFloor`,
  `addTestModule`, `addTestRun`, `addFrontEnds`, `addApp`, `addAppInstall`. New
  build helpers go there too; front-end steps go in `addFrontEnds`, never in
  `build` directly.
- `build` always declares the library (`lib`), its tests and the docs (`docs`,
  `docs-serve`, zigbuildx's `Docs`). Only when zigbase is the root package
  (`b.isRoot()`, ZIGSTYLE B.4.e) does it clone missing siblings
  (`Deps.cloneMissing`), read `package.zon`, and call `addFrontEnds`, which
  declares `cli`/`run`, `web`/`serve`, the app's test module, `package`, and,
  with `-Dapp`, `addApp`. A project taking zigbase for its library never sees
  `cli/`, `web/`, `app/` or ziggui.
- `make test` runs four separate test binaries: `src/`, `cli/`, `web/`, and
  `app/module.zig` over ziggui's core barrel (no SDL). Every module shares one
  `config` module (`options.createModule()`), since a file may belong to only one
  module.

### The native app

- `addApp` builds `app/main.zig` over ziggui's app barrel, which `linkApp`
  returns (it links SDL3); `build.zig` reaches ziggui's `build.zig` through
  `zigbuildx.Deps.lazyImport`, never `@import("ziggui")`. It assembles the bundle
  once (`App.addBundle`) and hands it to `App.addInstall` (the `app` step and the
  default install) and `addAppInstall`.
- `App.addInstall` writes the bundle's `Info.plist` and the Linux desktop entry;
  don't hand-write either. On macOS the bundle sits at the top of the prefix
  (`zig-out/Zig Base.app`); on Linux `bin/zigbase` plus
  `share/applications/zigbase.desktop`. zigbuildx (≥ 7.6) gives every bundle a
  `CFBundleDocumentTypes` entry (any file or folder, Viewer, `Alternate` rank) so
  macOS does not hold a launch's open-document event; it cannot be turned off.
- `app-install` (`addAppInstall`) copies the bundle into the directory
  zigbuildx's `Install.resolve` gives `package.zon`'s `.application` product
  (`~/Applications`), replacing any copy there. Zig's install steps write only
  under the prefix, so it is a `/bin/sh` `mkdir`/`rm`/`cp` step, always rerun.
  It fails for a non-macOS target, off a Mac host, or when `package.zon` lists no
  such product. `make app-install` uses it on macOS; on Linux it installs with
  `--prefix ~/.local`, which puts the executable in `~/.local/bin`, the same
  product's Linux directory.
- Zig's linker ad-hoc signs the arm64 executable, which is enough for the bundle
  to run locally.

### Names: build.zig.zon and package.zon

- `build.zig.zon` is the source of truth for the package name and version;
  `build.zig` derives both from it. `.fingerprint` is derived from the name, so a
  clone needs a new one or the package will not build.
- `package.zon` is what zigbuildx's `Package` and `Install` read.
  `Config.package_info` holds it as `zigbuildx.Package.readInfo` reads it (root
  only): `product_name` names the macOS bundle, the app executable and
  `config.app_name`; `product_bundle_identifier` the `CFBundleIdentifier`; the
  package `name` the Linux files (through `AppBundle.linux_name`); `products`
  holds the app as an `.application`, named `product_name`. Without
  `product_name` and `product_bundle_identifier`, `app` fails with a message and
  nothing else does.
- The package, module and library are `zigbase`; only the CLI executable is
  `zbase` (`cli_name` in `build.zig`). The Makefile reads `APP_NAME` and
  `PACKAGE_NAME` from `package.zon`.
- **`cli_name` must differ from the app's names by more than case.** They all
  install to `bin/` (the app as the package `name` on Linux, as `product_name`
  on Windows), and on a case-insensitive filesystem `zbase` and `ZBase` would be
  one file that each build overwrites.

### Platforms and packages

`make` is build, format, test, then the host's platform target
(`HOST_PLATFORM`): `make macos` (the bundle; refuses off a Mac), `make linux` and
`make windows` (the app, `-Dapp`, for every CPU in `LINUX_ARCHS`/`WINDOWS_ARCHS`,
x86_64 and aarch64, into `zig-out/<target>`). `make linux-deb` is
`zig build package -Dapp` per CPU: a `.deb` and an `.rpm` of the CLI, the web
console and the app (`addFrontEnds` declares the step with zigbuildx's
`Package`), linked against glibc `LINUX_GLIBC` (2.30), the floor `package.zon`'s
`deb_depends`/`rpm_requires` state; raise both together. On macOS `package -Dapp`
makes a `.dmg`. The per-CPU rules are made by `$(eval)`, since macOS's make 3.81
can pick the wrong pattern rule.

## Hard constraints

- **Zig 0.17.1** (`.minimum_zig_version` in `build.zig.zon`; ziggui and zigbuildx
  require it).
- **Never add a third-party dependency.** Local (first-party) dependencies are
  fine. `.dependencies` holds:
  - `zigbuildx` (`Deps`, `Xcode`, `App`, `Package`, `Install`, `Docs`):
    build-only, imported by `build.zig` and never by the module, pinned by
    `.url` + `.hash` (`zig fetch --save=zigbuildx "git+…?ref=vX.Y.Z"`), never
    `.path`.
  - `ziggui`: a sibling `.path` (`../ziggui`) with `.clone` and `.lazy = true`,
    which `Deps.cloneMissing` clones when missing. It is wired only in
    `addFrontEnds`, and only `app/` imports it. Never pass `--fork` for it: a fork
    replaces only `.url` + `.hash` dependencies and fails on a `.path`.
  - SDL3 is ziggui's own third-party dependency, the one exception. It is lazy
    and fetched only through `linkApp`, under `-Dapp`, so a plain `zig build` or
    `test` never fetches it.
- **macOS 26.0 is the floor** (`macos_min` in `build.zig`, a full semver:
  `26.0.0`). `zigbuildx.Xcode.standardTargetOptions` stamps it on every
  artifact; `-Dmacos-min` may raise it, and `checkMacosFloor` fails configure for
  any macOS target below it, including a versioned `-Dtarget`.
- `.paths = .{ "src" }` — only `src/` ships to consumers. Nothing in `cli/`,
  `web/` or `app/` may be part of the library's public surface.
- Building on macOS resolves the Xcode SDK and hardcodes `.cpu_arch = .aarch64`;
  it fails with `error.FailedToResolveSDK` without an SDK. Apple Silicon only.
- **Never call `codesign` (or other Xcode command-line tools) from the Makefile**
  — they are not guaranteed to be installed.

## Commands

`make validate` (`clean format lint build test`) is the pre-commit gate — run it
before declaring work done. `make format`, `make lint`, and `make validate` come
from `../styleguide/Makefile.in`. `make help` and the Makefile cover the rest.

- `zig build test -Dtest-filter=<text>` runs only the tests whose names contain
  `<text>`, in each binary.
- `make app` is `zig build app -Dapp --release=fast`, then opens
  `zig-out/Zig Base.app` (Linux: runs `zig-out/bin/zigbase`). The first `-Dapp`
  build fetches and compiles SDL3.
- `make install` stays CLI-only (`~/.local/bin/zbase`); `make app-install`
  installs the app (see *The native app*).
- `make demo` binds a random user-range port and opens a browser. `make docs`
  writes `zig-out/docs`, then serves it (`zig build docs-serve`, zigbuildx's
  `Docs.addServe`) on a free loopback port, opens a browser, and blocks until
  interrupted. No `python3`.

## Gotchas

- `app/main.zig` is compiled only by `-Dapp`, which `make validate` does not run;
  after touching it or `addApp`/`addAppInstall`, run `zig build -Dapp`.
- `make lint` fails on any finding: zlintpre's summary is checked, and zlint runs
  with `-c ../styleguide --deny-warnings`, so warnings are errors. New source
  roots go in `ZIG_DIRS` in the Makefile.
- **For stdout/stderr use `std.Io.File.stdout().writerStreaming(io, &buf)`, not
  `.writer(...)`.** `writer()` defaults to *positional* writes, which interleave
  destructively with the streaming writes `std.log` makes to the same terminal.

## Cloning

A clone renames the placeholders: `build.zig.zon`'s `.name`, `.description`,
`.version` and a new `.fingerprint`; `cli_name` in `build.zig` (`zbase`);
`package.zon`'s `name`, `product_name`, `product_bundle_identifier` and the
`products` entry (`zigbase`, `ZigBase`, `com.example.zigbase`, `ZigBase`), with
its summary, maintainer, license and homepage; and the `.zigbase_<module>` log
scopes.

A clone with no GUI deletes `app/`, the GUI section of `Config.addFrontEnds` and
its helpers (`Config.addApp`, `Config.addAppInstall`), the `ziggui` dependency,
`app` from `ZIG_DIRS`, the app Makefile targets (`app`, `app-install`, `macos`,
`linux`, `linux-deb`'s `-Dapp`, `windows`), and `product_name`,
`product_bundle_identifier` and `products` from `package.zon`.

## Style

`../styleguide/ZIGSTYLE.md` is authoritative and imported below — conform code to it,
not the reverse. The rule most often broken by habit: **enum variants are
camelCase** (`.startOfBlock`), unlike Zig std.

**Before using any `std` API, check `../styleguide/ZIGMIGRATE.md`.** Zig 0.16 removed
or reshaped a lot (`std.net`, `std.fs.File`, `std.crypto.random`,
`GeneralPurposeAllocator`, managed `std.ArrayList`). Never use a deprecated API,
and clear any deprecation warning in the same change that produced it.

`../styleguide` is the shared sibling checkout (its own repo) — never edit it from
this repo; flag upstream if a rule is wrong.

@../styleguide/ZIGSTYLE.md
