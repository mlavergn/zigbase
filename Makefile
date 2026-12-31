###############################################
#
# Makefile — zigbase
#
# `make` builds, formats and tests, then builds this platform's app (`make
# macos`, `make linux` or `make windows`); `make validate` is the pre-commit
# gate.
#
###############################################

# Source roots `make format` and `make lint` cover; set before the include.
ZIG_DIRS := src cli web app tv phone watch

# Optional include to extend the makefile targets
-include ../styleguide/Makefile.in

.DEFAULT_GOAL := all

.PHONY: all build dist install app-install app run demo macos linux linux-deb windows tv phone watch targets \
	test docs tag st open github clone claude clean

# ---------------------------------------------
# Configuration
# ---------------------------------------------

# The released version, read from build.zig.zon (the source of truth).
VERSION := $(shell sed -n -E 's/^[[:space:]]*\.version[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' build.zig.zon)

# The release tag: `v` plus the version, as zigbuildx and ziggui tag theirs and
# every `?ref=vX.Y.Z` pin expects.
TAG := v$(VERSION)

# The native app's name, `product_name` in package.zon (the source of truth):
# the macOS bundle's. Its Linux executable is the package `name`.
APP_NAME := $(shell sed -n -E 's/^[[:space:]]*\.product_name[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' package.zon)
PACKAGE_NAME := $(shell sed -n -E 's/^[[:space:]]*\.name[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p' package.zon)

# The host's OS, for the platform targets (Windows has no uname).
ifeq ($(OS),Windows_NT)
HOST_OS := Windows
else
HOST_OS := $(shell uname -s)
endif

# The platform target `make` runs on this host: macos, linux or windows (none
# on an OS SDL3 is not built for).
ifeq ($(HOST_OS),Darwin)
HOST_PLATFORM := macos
else ifeq ($(HOST_OS),Linux)
HOST_PLATFORM := linux
else ifeq ($(HOST_OS),Windows)
HOST_PLATFORM := windows
else
HOST_PLATFORM :=
endif

# The CPUs `make linux`, `make linux-deb` and `make windows` build for, each
# into zig-out/<target>: `make linux-deb LINUX_ARCHS=aarch64` for one. Linux
# is against glibc, since SDL loads X11, Wayland and GL at run time, which a
# static musl binary cannot; Windows is mingw.
LINUX_ARCHS ?= x86_64 aarch64
WINDOWS_ARCHS ?= x86_64 aarch64

# The oldest glibc `make linux-deb` links against: the packages' libc6 and
# glibc requirement in package.zon, kept in step with it. Built against its
# symbols, a newer one fails to link rather than raising the floor unseen.
LINUX_GLIBC := 2.30

# The targets `make tv`, `make phone` and `make watch` build: the Simulator's,
# for the oldest OS each app runs on.
TV_TARGET ?= aarch64-tvos.26.0-simulator
PHONE_TARGET ?= aarch64-ios.26.0-simulator
WATCH_TARGET ?= aarch64-watchos.26.0-simulator

# ---------------------------------------------
# Primary workflows
# ---------------------------------------------

# Build, format, and test, then build this platform's app.
all: build format test $(HOST_PLATFORM)
	@echo "done"

# ---------------------------------------------
# Build
# ---------------------------------------------

# Build the library, the CLI and the web console.
build:
	zig build

# Build optimized for release.
dist:
	zig build --release=fast

# Install the release CLI (zbase) to ~/.local/bin.
install:
	zig build cli --release=fast --prefix "$(HOME)/.local"

# Install the native app for this user: on macOS the bundle where zigbuildx's
# Install puts package.zon's .application product (~/Applications); on Linux
# the executable to ~/.local/bin (the same product's directory) and its
# desktop entry under ~/.local/share. The first run fetches and builds SDL3.
app-install:
	@test -n "$(APP_NAME)" || { echo "❌ could not read product_name from package.zon"; exit 1; }
	@if [ "$$(uname -s)" = "Darwin" ]; then \
		zig build app-install -Dapp --release=fast; \
	else \
		zig build app -Dapp --release=fast --prefix "$(HOME)/.local"; \
	fi

# Build and open the native app: on macOS the bundle, on Linux the
# executable. The first run fetches and builds SDL3.
app:
	@test -n "$(APP_NAME)" || { echo "❌ could not read product_name from package.zon"; exit 1; }
	zig build app -Dapp --release=fast
	@if [ "$$(uname -s)" = "Darwin" ]; then \
		open -n "zig-out/$(APP_NAME).app"; \
	else \
		./zig-out/bin/$(PACKAGE_NAME); \
	fi

# Build and run the CLI. Pass arguments with `make run ARGS="Zig"`.
run:
	zig build run -- $(ARGS)

# Build and run the web console on a random port; it opens a browser itself.
demo:
	zig build serve

# ---------------------------------------------
# Platforms
# ---------------------------------------------

# Each builds the native app for that platform, ReleaseFast (with -Dapp, so
# the first run fetches and builds SDL3); `make` runs the host's.

# The macOS app bundle, zig-out/$(APP_NAME).app (Apple silicon), built on a Mac.
macos:
ifeq ($(HOST_OS),Darwin)
	zig build app -Dapp --release=fast
	@echo "built zig-out/$(APP_NAME).app"
else
	@echo "❌ make macos needs a Mac (the macOS SDK); on $(HOST_OS) use make linux or make windows"; exit 1
endif

# Every CPU's Linux app, packages, and Windows app; the per-CPU rules below.
linux: $(addprefix linux-,$(LINUX_ARCHS))
linux-deb: $(addprefix linux-deb-,$(LINUX_ARCHS))
windows: $(addprefix windows-,$(WINDOWS_ARCHS))

# One CPU's rules, declared for each in LINUX_ARCHS and WINDOWS_ARCHS (explicit
# rules: make 3.81, macOS's, could match `linux-%` before `linux-deb-%`).
#
# linux-<cpu>: the Linux app under zig-out/<cpu>-linux-gnu: bin/$(PACKAGE_NAME)
# and its desktop entry under share/, to copy into a prefix such as ~/.local.
#
# linux-deb-<cpu>: packages under zig-out/<cpu>-linux-gnu/package: a .deb (and
# an .rpm beside it) installing the CLI, the web console and the app under
# /usr, linked against glibc $(LINUX_GLIBC). Unsigned; built on any host. What
# the package says of itself is package.zon's.
define LINUX_RULES
.PHONY: linux-$(1) linux-deb-$(1)
linux-$(1):
	zig build app -Dapp --release=fast -Dtarget=$(1)-linux-gnu --prefix zig-out/$(1)-linux-gnu
	@echo "built zig-out/$(1)-linux-gnu/bin"

linux-deb-$(1):
	zig build package -Dapp --release=fast -Dtarget=$(1)-linux-gnu.$$(LINUX_GLIBC) --prefix zig-out/$(1)-linux-gnu
	@echo "built zig-out/$(1)-linux-gnu/package"
endef

# windows-<cpu>: the Windows app under zig-out/<cpu>-windows/bin.
define WINDOWS_RULES
.PHONY: windows-$(1)
windows-$(1):
	zig build app -Dapp --release=fast -Dtarget=$(1)-windows --prefix zig-out/$(1)-windows
	@echo "built zig-out/$(1)-windows/bin"
endef

$(foreach cpu,$(LINUX_ARCHS),$(eval $(call LINUX_RULES,$(cpu))))
$(foreach cpu,$(WINDOWS_ARCHS),$(eval $(call WINDOWS_RULES,$(cpu))))

# The Apple TV, iPhone and iPad, and Apple Watch apps, each built, installed in
# the Simulator (its booted device, else one it boots) and opened. They need
# Xcode with that platform; the first tv or phone run fetches and builds SDL3.
tv:
	zig build tv-run --release=fast -Dtarget=$(TV_TARGET)
phone:
	zig build phone-run --release=fast -Dtarget=$(PHONE_TARGET)
watch:
	zig build watch-run --release=fast -Dtarget=$(WATCH_TARGET)

# List every target Zig can build for.
targets:
	zig targets

# ---------------------------------------------
# Test
# ---------------------------------------------

# Run the unit test suite.
test:
	zig build test --summary all

# ---------------------------------------------
# Documentation
# ---------------------------------------------

# Build the API docs and serve them locally.
docs:
	zig build docs docs-serve

# ---------------------------------------------
# Release
# ---------------------------------------------

# Tag the build.zig.zon version as $(TAG) (e.g. v1.0.0) and push it.
tag:
	@test -n "$(VERSION)" || { echo "❌ could not read .version from build.zig.zon"; exit 1; }
	git tag -a "$(TAG)" -m "$(TAG)"
	git push
	git push --tags

# ---------------------------------------------
# Environment
# ---------------------------------------------

# Open the working copy in SourceTree.
st:
	open -a SourceTree .

# Open the project in the editor.
open:
	code .

# Open the repository on GitHub.
github:
	open "https://github.com/mlavergn/zigbase"

# Clone a fresh working copy.
clone:
	git clone git@github.com:mlavergn/zigbase.git

# Start Claude Code here.
claude:
	claude

# ---------------------------------------------
# Housekeeping
# ---------------------------------------------

# Remove every build artifact.
clean:
	rm -rf .zig-cache
	rm -rf zig-out
