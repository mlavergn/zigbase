const std = @import("std");
const log = std.log.scoped(.zigbase_build);
const builtin = @import("builtin");

const zigbuildx = @import("zigbuildx");
const zon = @import("build.zig.zon");

/// The CLI executable's name; a clone renames it. It must differ from the
/// app's names (package.zon's `name` and `product_name`) by more than case,
/// or two overwrite each other in `bin/` on a case-insensitive filesystem
/// (macOS, Windows).
const cli_name = "zbase";
/// The oldest macOS the builds run on, and the lowest `-Dmacos-min` accepts;
/// a full semantic version, so `std.SemanticVersion.parse` reads it.
const macos_min = "26.0.0";

/// One of the device apps `Config.addDeviceApp` declares.
const DeviceApp = struct {
    const Self = @This();

    /// The step's name, which is also the app's directory: `tv`.
    step: []const u8,
    /// What the app runs on, in words.
    label: []const u8,
    /// The OS its targets have.
    os: std.Target.Os.Tag,
    /// Raw `Info.plist` lines the platform wants beside `Ipa`'s own.
    plist_extra: []const u8 = "",
};

/// The names, paths and options every part of the build graph shares, and
/// the helpers that declare its pieces from them.
const Config = struct {
    const Self = @This();

    /// The package name, from `build.zig.zon`: also the library module's
    /// import name and the library's.
    name: []const u8,
    /// The CLI executable's name.
    cli_name: []const u8,
    /// The web console executable's name.
    web_name: []const u8,
    /// What package.zon says (`Package.readInfo`): the app's name and bundle
    /// identifier (`product_name`, `product_bundle_identifier`), and the
    /// package `name` its Linux files take. Empty fields when the file does
    /// not read, which fail only `app` and `package`.
    package_info: zigbuildx.PackageInfo,
    /// The resolved target, with the macOS floor applied.
    target: std.Build.ResolvedTarget,
    /// The optimize mode.
    optimize: std.lang.Optimize,
    /// The library's root source file.
    module_source_file: std.Build.LazyPath,
    /// The CLI's root source file.
    cli_source_file: std.Build.LazyPath,

    /// Fails the build when the target is macOS with a floor below `macos_min`,
    /// whether `-Dmacos-min` or `-Dtarget`'s own version set it.
    ///
    /// - `self`: the build's configuration.
    /// - Returns: nothing when the floor holds; `error.MacosMinTooLow` otherwise.
    fn checkMacosFloor(self: *const Self) !void {
        if (self.target.result.os.tag != .macos) {
            return;
        }
        const floor = try std.SemanticVersion.parse(macos_min);
        const min = self.target.result.os.version_range.semver.min;
        if (min.order(floor) == .lt) {
            log.err("macOS {f} is below the {s} floor; raise -Dmacos-min, or give -Dtarget a version (aarch64-macos.{s})", .{ min, macos_min, macos_min });
            return error.MacosMinTooLow;
        }
    }

    /// Declares a test module over `root`: one executable's barrel, importing the
    /// library and `config` as that executable does.
    ///
    /// - `self`: the build's configuration.
    /// - `b`: the build graph.
    /// - `config_module`: the `config` options module.
    /// - `module`: the zigbase library module.
    /// - `root`: the barrel, relative to the build root.
    /// - Returns: the module.
    fn addTestModule(self: *const Self, b: *std.Build, config_module: *std.Build.Module, module: *std.Build.Module, root: []const u8) *std.Build.Module {
        const test_module = b.createModule(.{
            .root_source_file = b.path(root),
            .target = self.target,
            .optimize = self.optimize,
        });
        test_module.addImport("config", config_module);
        test_module.addImport(self.name, module);
        return test_module;
    }

    /// Declares a test binary over `root_module` and runs it, every time, as part
    /// of `tests_step`.
    ///
    /// - `b`: the build graph.
    /// - `tests_step`: the `test` step.
    /// - `filters`: `-Dtest-filter`, or empty to run every test.
    /// - `root_module`: the module whose tests to run.
    fn addTestRun(b: *std.Build, tests_step: *std.Build.Step, filters: []const []const u8, root_module: *std.Build.Module) void {
        const tests = b.addTest(.{ .root_module = root_module, .filters = filters });
        const tests_run = b.addRunArtifact(tests);
        // force tests to run on every test run
        tests_run.has_side_effects = true;
        tests_step.dependOn(&tests_run.step);
    }

    /// Declares the native app and its `app` and `app-install` steps: the
    /// executable, over ziggui's app barrel (`linkApp`, which links SDL3),
    /// installed by the default install step. On macOS it is a `Zig Base.app`
    /// bundle at the top of the prefix (`Info.plist` from build.zig.zon and
    /// package.zon) whose executable carries the linker's ad-hoc signature; on
    /// Linux `bin/zigbase` with a desktop entry under `share/`. Its names are
    /// package.zon's.
    ///
    /// - `self`: the build's configuration.
    /// - `b`: the build graph.
    /// - `config_module`: the `config` options module.
    /// - `module`: the zigbase library module.
    /// - `lib`: the library, which carries the macOS frameworks.
    /// - `ziggui_dep`: the ziggui dependency.
    /// - Returns: the app, for the packages, or null while ziggui is missing or
    ///   package.zon does not name it; propagates macOS SDK resolution failure.
    fn addApp(self: *const Self, b: *std.Build, config_module: *std.Build.Module, module: *std.Build.Module, lib: *std.Build.Step.Compile, ziggui_dep: *std.Build.Dependency) !?zigbuildx.AppBundle {
        const app_step = b.step("app", "Build the native app (with -Dapp)");
        const info = self.package_info;
        if (info.product_name.len == 0 or info.product_bundle_identifier.len == 0) {
            app_step.dependOn(&b.addFail("package.zon must set product_name and product_bundle_identifier, which name the app (zig build package says what else is wrong with it)").step);
            return null;
        }
        // ziggui's `build.zig`, for `linkApp`; null, with a warning, while the
        // sibling is missing. `@import("build.zig")` is this file's struct, the
        // one asking, which `@This()` inside `Config` is not.
        const ziggui_build = zigbuildx.Deps.lazyImport(b, @import("build.zig"), "ziggui") orelse return null;
        // An explicit macOS target needs the SDK spelled out.
        const xcode = try zigbuildx.Xcode.initFor(b, self.target);
        const ziggui_app_module = ziggui_build.linkApp(ziggui_dep, .{
            .target = self.target,
            .optimize = self.optimize,
            .macos_sdk = if (xcode.loaded) xcode.sdk else null,
        });

        const exe = b.addExecutable(.{
            .name = info.product_name,
            .root_module = b.createModule(.{
                .root_source_file = b.path("app/main.zig"),
                .target = self.target,
                .optimize = self.optimize,
                .link_libc = true,
            }),
        });
        exe.root_module.addImport("config", config_module);
        exe.root_module.addImport(self.name, module);
        exe.root_module.addImport("ziggui", ziggui_app_module);
        exe.root_module.linkLibrary(lib);

        // A macOS `.app`, or on Linux `bin/zigbase` with its desktop entry
        // (`Name=Zig Base`): the Linux files take the package name.
        const bundle: zigbuildx.AppBundle = .{
            .name = info.product_name,
            .identifier = info.product_bundle_identifier,
            .linux_name = info.name,
            .version = zon.version,
            .exe = exe,
            .comment = zon.description,
        };
        // The `.app` (null off macOS), assembled once for both installs.
        const bundle_dir = zigbuildx.App.addBundle(b, bundle);
        const install = zigbuildx.App.addInstall(b, bundle, bundle_dir);
        app_step.dependOn(install);
        b.getInstallStep().dependOn(install);
        self.addAppInstall(b, bundle_dir);
        return bundle;
    }

    /// Declares the `app-install` step: the macOS bundle copied, for this user,
    /// into the directory zigbuildx's `Install` gives package.zon's
    /// `.application` product (`~/Applications`), replacing any copy there.
    /// It fails off macOS, and when package.zon lists no such product.
    ///
    /// - `self`: the build's configuration.
    /// - `b`: the build graph.
    /// - `bundle_dir`: the `.app` (`App.addBundle`), null for a target other than macOS.
    fn addAppInstall(self: *const Self, b: *std.Build, bundle_dir: ?std.Build.LazyPath) void {
        const step = b.step("app-install", "Install the native app bundle for this user (with -Dapp, on macOS)");
        const name = self.package_info.product_name;
        const found = zigbuildx.Install.resolve(b, .{ .name = name, .target = self.target });
        const directory = found.directory orelse {
            step.dependOn(&b.addFail(found.problem.?).step);
            return;
        };
        const bundle = bundle_dir orelse {
            step.dependOn(&b.addFail("app-install installs the macOS bundle; build for macOS, or use make app-install").step);
            return;
        };
        if (builtin.os.tag != .macos) {
            step.dependOn(&b.addFail("app-install copies the bundle into this user's directory, so it runs on a Mac").step);
            return;
        }
        // `~` is this user's home: the build runs where it installs.
        const home = b.graph.environ_map.get("HOME") orelse {
            step.dependOn(&b.addFail("app-install needs HOME to place the bundle").step);
            return;
        };
        const dir = if (std.mem.startsWith(u8, directory, "~")) b.fmt("{s}{s}", .{ home, directory[1..] }) else directory;
        // Zig's install steps write only under the prefix, so this one copies.
        // $1 the directory, $2 the bundle's name, $3 the built bundle.
        const script = "mkdir -p \"$1\" && rm -rf \"$1/$2\" && cp -R \"$3\" \"$1/$2\" && echo \"installed $1/$2\"";
        const copy = b.addSystemCommand(&.{ "/bin/sh", "-c", script, "sh", dir, b.fmt("{s}.app", .{name}) });
        copy.addDirectoryArg2(bundle, .{});
        // Copy every time, so a bundle removed by hand comes back.
        copy.has_side_effects = true;
        step.dependOn(&copy.step);
    }

    /// Declares one device app over ziggui, `tv/`, `phone/` or `watch/`: its
    /// headless tests on `tests_step`, its `<step>` step, which builds
    /// `zig-out/<cpu>-<os>[-simulator]/Zig Base.app` (zigbuildx's `Ipa`, or
    /// `addWatchBundle`), and `<step>-run`, which launches it in the
    /// Simulator (`Simulator.addRun`). Both steps fail for a target of another
    /// OS, or one that states no minimum version; only a tvOS or iOS target
    /// fetches SDL3. The executable carries the linker's ad-hoc signature,
    /// which the Simulator takes; a device needs an identity, which a clone
    /// gives `Ipa`.
    ///
    /// - `self`: the build's configuration.
    /// - `b`: the build graph.
    /// - `device`: which app.
    /// - `config_module`: the `config` options module.
    /// - `module`: the zigbase library module.
    /// - `lib`: the library, which carries the SDK's frameworks.
    /// - `ziggui_dep`: the ziggui dependency.
    /// - `tests_step`: the `test` step.
    /// - `test_filters`: `-Dtest-filter`, or empty to run every test.
    /// - Returns: nothing; propagates allocation and SDK resolution failures.
    fn addDeviceApp(self: *const Self, b: *std.Build, device: DeviceApp, config_module: *std.Build.Module, module: *std.Build.Module, lib: *std.Build.Step.Compile, ziggui_dep: *std.Build.Dependency, tests_step: *std.Build.Step, test_filters: []const []const u8) !void {
        const tests_module = self.addTestModule(b, config_module, module, b.fmt("{s}/module.zig", .{device.step}));
        tests_module.addImport("ziggui", ziggui_dep.module("ziggui"));
        Self.addTestRun(b, tests_step, test_filters, tests_module);

        const step = b.step(device.step, b.fmt("Build the {s} app (with -Dtarget=aarch64-{t}.26.0-simulator)", .{ device.label, device.os }));
        const run_step = b.step(b.fmt("{s}-run", .{device.step}), b.fmt("Run the {s} app in the Simulator", .{device.label}));
        const info = self.package_info;
        const problem: ?[]const u8 = if (self.target.result.os.tag != device.os)
            b.fmt("the {s} app needs a {t} target: -Dtarget=aarch64-{t}.26.0-simulator, or make {s}", .{ device.label, device.os, device.os, device.step })
        else if (info.product_name.len == 0 or info.product_bundle_identifier.len == 0)
            "package.zon must set product_name and product_bundle_identifier, which name the app"
        else if (try zigbuildx.App.osVersionMin(b.allocator, self.target.query) == null)
            b.fmt("the {s} app's target states no minimum version: -Dtarget=aarch64-{t}.26.0-simulator, or make {s}", .{ device.label, device.os, device.step })
        else
            null;
        if (problem) |message| {
            const failed = b.addFail(message);
            step.dependOn(&failed.step);
            run_step.dependOn(&failed.step);
            return;
        }
        const ziggui_build = zigbuildx.Deps.lazyImport(b, @import("build.zig"), "ziggui") orelse return;
        const xcode = try zigbuildx.Xcode.initFor(b, self.target);
        const root_module = b.createModule(.{
            .root_source_file = b.path(b.fmt("{s}/main.zig", .{device.step})),
            .target = self.target,
            .optimize = self.optimize,
            .link_libc = true,
        });
        root_module.addImport("config", config_module);
        root_module.addImport(self.name, module);

        const app = if (device.os == .watchos) watch: {
            // Only `swiftc` links SwiftUI, so the app's Zig is a library.
            const library = b.addLibrary(.{ .name = b.fmt("{s}-watch", .{self.name}), .root_module = root_module, .linkage = .static });
            try xcode.configure(library);
            root_module.addImport("ziggui", ziggui_dep.module("ziggui"));
            break :watch try self.addWatchBundle(b, ziggui_build.linkWatchApp(ziggui_dep, .{ .name = info.product_name, .library = library }));
        } else uikit: {
            const exe = b.addExecutable(.{ .name = info.product_name, .root_module = root_module });
            try xcode.configure(exe);
            root_module.addImport("ziggui", ziggui_build.linkApp(ziggui_dep, .{
                .target = self.target,
                .optimize = self.optimize,
                .macos_sdk = if (xcode.loaded) xcode.sdk else null,
            }));
            root_module.linkLibrary(lib);
            break :uikit zigbuildx.Ipa.add(b, .{
                .name = info.product_name,
                .identifier = info.product_bundle_identifier,
                .version = zon.version,
                .exe = exe,
                .plist_extra = device.plist_extra,
            }).app;
        };
        const suffix = if (self.target.result.abi == .simulator) "-simulator" else "";
        const folder = b.fmt("{t}-{t}{s}/{s}.app", .{ self.target.result.cpu.arch, device.os, suffix, info.product_name });
        step.dependOn(&b.addInstallDirectory(.{ .source_dir = app, .install_dir = .prefix, .install_subdir = folder }).step);
        run_step.dependOn(zigbuildx.Simulator.addRun(b, .{ .app = app, .identifier = info.product_bundle_identifier, .target = self.target }));
    }

    /// Lays out the watch app's bundle, which zigbuildx's `Ipa` does only for
    /// the watchOS Simulator, not a device: the executable and an `Info.plist`
    /// saying it is an app of the watch's own, with no iPhone app beside it.
    ///
    /// - `self`: the build's configuration.
    /// - `b`: the build graph.
    /// - `exe`: the executable (`linkWatchApp`).
    /// - Returns: the `.app`; propagates allocation failure.
    fn addWatchBundle(self: *const Self, b: *std.Build, exe: std.Build.LazyPath) !std.Build.LazyPath {
        const info = self.package_info;
        const plist_name = try zigbuildx.App.xmlEscaped(b.allocator, info.product_name);
        const plist_identifier = try zigbuildx.App.xmlEscaped(b.allocator, info.product_bundle_identifier);
        const min = self.target.result.os.version_range.semver.min;
        const platform = if (self.target.result.abi == .simulator) "WatchSimulator" else "WatchOS";
        const plist = b.fmt(
            \\<?xml version="1.0" encoding="UTF-8"?>
            \\<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            \\<plist version="1.0">
            \\<dict>
            \\    <key>CFBundleDevelopmentRegion</key><string>en</string>
            \\    <key>CFBundleDisplayName</key><string>{s}</string>
            \\    <key>CFBundleExecutable</key><string>{s}</string>
            \\    <key>CFBundleIdentifier</key><string>{s}</string>
            \\    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
            \\    <key>CFBundleName</key><string>{s}</string>
            \\    <key>CFBundlePackageType</key><string>APPL</string>
            \\    <key>CFBundleShortVersionString</key><string>{s}</string>
            \\    <key>CFBundleSupportedPlatforms</key><array><string>{s}</string></array>
            \\    <key>CFBundleVersion</key><string>{s}</string>
            \\    <key>MinimumOSVersion</key><string>{d}.{d}</string>
            \\    <key>UIDeviceFamily</key><array><integer>4</integer></array>
            \\    <key>WKApplication</key><true/>
            \\    <key>WKWatchOnly</key><true/>
            \\</dict>
            \\</plist>
            \\
        , .{ plist_name, plist_name, plist_identifier, plist_name, zon.version, platform, zon.version, min.major, min.minor });
        const files = b.addWriteFiles();
        const name = b.fmt("{s}.app", .{info.product_name});
        _ = files.addCopyFile(exe, b.fmt("{s}/{s}", .{ name, info.product_name }));
        _ = files.add(b.fmt("{s}/Info.plist", .{name}), plist);
        return files.getDirectory().path(b, name);
    }

    /// Declares the front ends: the CLI (`cli`, `run`), the web console
    /// (`web`, `serve`), the native app (`app`, `app-install`, with `-Dapp`),
    /// the device apps (`tv`, `phone`, `watch`, each with a `-run`), their
    /// packages (`package`), and their test binaries on `tests_step`. Called
    /// only when zigbase is the root package, so a project taking it for the
    /// library never needs a front end or ziggui (ZIGSTYLE B.4.e).
    ///
    /// - `self`: the build's configuration.
    /// - `b`: the build graph.
    /// - `config_module`: the `config` options module.
    /// - `module`: the zigbase library module.
    /// - `lib`: the static library.
    /// - `tests_step`: the `test` step.
    /// - `test_filters`: `-Dtest-filter`, or empty to run every test.
    /// - Returns: nothing; propagates `error.LazyDependencyNeeded`, and
    ///   allocation and SDK resolution failures.
    fn addFrontEnds(self: *const Self, b: *std.Build, config_module: *std.Build.Module, module: *std.Build.Module, lib: *std.Build.Step.Compile, tests_step: *std.Build.Step, test_filters: []const []const u8) !void {
        // ---------------------------------------------------------------------
        // CLI

        const cli = b.addExecutable(.{
            .name = self.cli_name,
            .root_module = b.createModule(.{
                .root_source_file = self.cli_source_file,
                .target = self.target,
                .optimize = self.optimize,
            }),
        });
        cli.root_module.addImport("config", config_module);
        cli.root_module.addImport(self.name, module);
        cli.root_module.linkLibrary(lib);

        // One install, shared by the default install step and `cli`.
        const cli_install = b.addInstallArtifact(cli, .{});
        b.getInstallStep().dependOn(&cli_install.step);
        const cli_step = b.step("cli", "Build the CLI app");
        cli_step.dependOn(&cli_install.step);

        const cli_run = b.addRunArtifact(cli);
        // Run from the installation directory.
        cli_run.step.dependOn(b.getInstallStep());
        // Support arguments like: `zig build run -- argA argB`
        cli_run.addPassthruArgs();

        const run_step = b.step("run", "Run the CLI app");
        run_step.dependOn(&cli_run.step);

        Self.addTestRun(b, tests_step, test_filters, self.addTestModule(b, config_module, module, "cli/module.zig"));

        // ---------------------------------------------------------------------
        // Web console

        const web = b.addExecutable(.{
            .name = self.web_name,
            .root_module = b.createModule(.{
                .root_source_file = b.path("web/main.zig"),
                .target = self.target,
                .optimize = self.optimize,
            }),
        });
        web.root_module.addImport("config", config_module);
        web.root_module.addImport(self.name, module);
        web.root_module.linkLibrary(lib);

        const web_install = b.addInstallArtifact(web, .{});
        b.getInstallStep().dependOn(&web_install.step);
        const web_step = b.step("web", "Build the web console");
        web_step.dependOn(&web_install.step);

        const web_run = b.addRunArtifact(web);
        web_run.step.dependOn(b.getInstallStep());
        web_run.addPassthruArgs();

        const web_run_step = b.step("serve", "Run the web console");
        web_run_step.dependOn(&web_run.step);

        Self.addTestRun(b, tests_step, test_filters, self.addTestModule(b, config_module, module, "web/module.zig"));

        // ---------------------------------------------------------------------
        // GUI

        // The native app (`app/`), drawn by ziggui. Its modules build and test
        // headless on ziggui's core barrel; the executable, which links SDL3
        // through ziggui's `linkApp`, is configured only with `-Dapp`, so a
        // plain `zig build` never fetches SDL.
        const ziggui_dep = try b.dependencyLazy("ziggui", .{
            .target = self.target,
            .optimize = self.optimize,
        });

        const gui_tests_module = self.addTestModule(b, config_module, module, "app/module.zig");
        gui_tests_module.addImport("ziggui", ziggui_dep.module("ziggui"));
        Self.addTestRun(b, tests_step, test_filters, gui_tests_module);

        try self.addDeviceApp(b, .{
            .step = "tv",
            .label = "Apple TV",
            .os = .tvos,
        }, config_module, module, lib, ziggui_dep, tests_step, test_filters);
        try self.addDeviceApp(b, .{
            .step = "phone",
            .label = "iPhone and iPad",
            .os = .ios,
            // An iPad app must take every orientation, or say it wants the whole screen.
            .plist_extra = "    <key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationPortraitUpsideDown</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>",
        }, config_module, module, lib, ziggui_dep, tests_step, test_filters);
        try self.addDeviceApp(b, .{
            .step = "watch",
            .label = "Apple Watch",
            .os = .watchos,
        }, config_module, module, lib, ziggui_dep, tests_step, test_filters);

        const app = if (b.option(bool, "app", "Build the native app (fetches and builds SDL3)") orelse false)
            try self.addApp(b, config_module, module, lib, ziggui_dep)
        else
            null;

        // ---------------------------------------------------------------------
        // Packages

        // `zig build package`: for a Linux target a .deb and an .rpm of the
        // CLI, the web console and, with -Dapp, the app; for macOS (with
        // -Dapp) a .dmg of the app; into zig-out/package. What they say of
        // themselves is package.zon's.
        _ = zigbuildx.Package.add(b, .{ .programs = &.{ cli, web }, .app = app });
    }
};

/// Declares the build graph for the zigbase library, CLI, web console, native
/// app, device apps, tests, and docs.
///
/// Serves as the entry point the Zig build runner invokes to wire up every
/// build step consumers rely on — `lib`, `test`, `docs`, `docs-serve`, and,
/// when zigbase is the root package, `cli`, `run`, `web`, `serve`, `tv`,
/// `phone` and `watch` (each with a `-run`), `package`, and with `-Dapp` `app`
/// and `app-install` — plus the standard target, optimize, and test-filter
/// options, and `-Dmacos-min`. For an Apple target it adds the resolved SDK
/// framework path so linking succeeds. Called once per build invocation.
///
/// - `b`: the build graph the steps and options are registered on.
/// - Returns: nothing on success; propagates errors from option parsing,
///   allocation, the macOS floor check, and Apple SDK resolution.
pub fn build(b: *std.Build) !void {
    // Pre-flight: ensure any local dependencies are cloned; the root build only.
    if (b.isRoot()) {
        zigbuildx.Deps.cloneMissing(b, zon);
    }

    // Build config
    const cfg = Config{
        .name = @tagName(zon.name),
        .cli_name = cli_name,
        .web_name = @tagName(zon.name) ++ "-web",
        // Read only for the root, whose front ends use it.
        .package_info = if (b.isRoot()) zigbuildx.Package.readInfo(b) orelse .{} else .{},
        // `-Dtarget`, plus `-Dmacos-min`: the floor the binaries and the app's Info.plist state.
        .target = try zigbuildx.Xcode.standardTargetOptions(b, macos_min),
        .optimize = b.standardOptimizeOption(.{}),
        .module_source_file = b.path("src/module.zig"),
        .cli_source_file = b.path("cli/main.zig"),
    };

    try cfg.checkMacosFloor();

    // Build options
    const options = b.addOptions();
    // The GUI's name, package.zon's `product_name`: the window title reads it,
    // as the bundle and the desktop entry do.
    options.addOption([:0]const u8, "app_name", try b.allocator.dupeSentinel(u8, cfg.package_info.product_name, 0));

    // Each test binary runs only the tests whose names contain this text.
    const test_filter = b.option([]const u8, "test-filter", "Run unit tests that match filter");
    const test_filters: []const []const u8 = if (test_filter) |filter| b.graph.dupeStrings(&.{filter}) else &.{};

    // One module over the options, so every module that imports `config` shares it.
    const config_module = options.createModule();

    // -------------------------------------------------------------------------
    // Module

    const module = b.addModule(cfg.name, .{
        .root_source_file = cfg.module_source_file,
        .target = cfg.target,
        .optimize = cfg.optimize,
    });
    module.addImport("config", config_module);

    // -------------------------------------------------------------------------
    // Lib

    // Over `module` itself, which already imports `config`.
    const lib = b.addLibrary(.{ .name = cfg.name, .root_module = module, .linkage = .static });

    // The target's Apple SDK (macOS, or iOS, tvOS or watchOS for a device
    // app), resolved once for both libraries that link its frameworks.
    const xcode = try zigbuildx.Xcode.initFor(b, cfg.target);
    if (xcode.loaded) {
        xcode.addFrameworkPath(lib.root_module);
    }

    const lib_install = b.addInstallArtifact(lib, .{});
    const lib_step = b.step("lib", "Build static library");
    lib_step.dependOn(&lib_install.step);

    // -------------------------------------------------------------------------
    // Tests

    const tests_step = b.step("test", "Run unit tests");

    // The library, then each front end's barrel as its own module, so each
    // gets its own compile step. The GUI's is over ziggui's core barrel: no SDL.
    Config.addTestRun(b, tests_step, test_filters, module);

    // -------------------------------------------------------------------------
    // Front ends

    // The CLI, the web console, the GUI and the device apps. Wired only when
    // zigbase is the package being built: a project that takes it for the
    // library runs this `build` too, and must not need a front end or ziggui
    // (ZIGSTYLE B.4.e).
    if (b.isRoot()) {
        try cfg.addFrontEnds(b, config_module, module, lib, tests_step, test_filters);
    }

    // -------------------------------------------------------------------------
    // Docs

    // Autodoc roots a module at `root.zig`, or failing that at the file whose
    // basename matches the artifact name; with `src/module.zig` it can do
    // neither, and the site roots itself at an arbitrary import instead.
    // ZIGSTYLE requires the barrel to be `module.zig`, so docs build from a
    // sibling `root.zig`. It is the same module — the other sources come along.
    const docs_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = cfg.target,
        .optimize = cfg.optimize,
    });
    docs_mod.addImport("config", config_module);

    const docs_lib = b.addLibrary(.{
        .name = cfg.name,
        .root_module = docs_mod,
        .linkage = .static,
    });

    if (xcode.loaded) {
        xcode.addFrameworkPath(docs_lib.root_module);
    }

    const docs = b.addInstallDirectory(.{
        .source_dir = docs_lib.getEmittedDocs(),
        .install_dir = .prefix,
        .install_subdir = "docs",
    });

    const docs_step = b.step("docs", "Generate documentation");
    docs_step.dependOn(&docs.step);

    // Serves the site on a free loopback port and opens the browser; no python3.
    const docs_serve_step = b.step("docs-serve", "Serve the documentation until interrupted");
    docs_serve_step.dependOn(zigbuildx.Docs.addServe(b, docs_lib.getEmittedDocs(), 0));
}
