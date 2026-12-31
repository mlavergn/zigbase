const std = @import("std");
const log = std.log.scoped(.zigbase_phone_main);
const mod = @import("module.zig");

const builtin = @import("builtin");
const config = @import("config");
const ziggui = @import("ziggui");

/// Log configuration for the executable.
pub const std_options: std.Options = .{
    .log_level = if (builtin.mode == .debug) .debug else .warn,
};

/// The app's life inside UIKit's launch.
const Launch = struct {
    const Self = @This();

    /// What the runtime handed `main`, valid while the launch runs.
    init: std.process.Init,

    /// The launch's body, which `runMain` calls once UIKit is up.
    ///
    /// - `context`: the launch.
    fn run(context: *anyopaque) void {
        const self: *Self = @ptrCast(@alignCast(context));
        self.show() catch |err| log.err("the app stopped [{t}]", .{err});
    }

    /// Shows the window over the whole screen until the app ends.
    ///
    /// - `self`: the launch.
    /// - Returns: nothing; propagates allocation and window-system failures.
    fn show(self: *Self) !void {
        var window = try mod.Window.init(self.init.gpa);
        defer window.deinit();

        try ziggui.App.shared().run(self.init.gpa, self.init.io, mod.Window, &window, .{
            .title = config.app_name,
        }, mod.Window.body, null);
    }
};

/// Entry point for the zigbase iPhone and iPad app.
///
/// UIKit owns the main thread on iOS, so `main` hands the app to its launch
/// (`ziggui.App.runMain`), which never returns. Everything the screen shows
/// lives in `mod.Window` so it stays reachable from the unit test suite.
///
/// - `init`: process capabilities supplied by the runtime (allocator, IO, args).
pub fn main(init: std.process.Init) void {
    log.debug("{s}:{d} :: {s}", .{ @src().file, @src().line, @src().fn_name });

    var launch = Launch{ .init = init };
    ziggui.App.shared().runMain(&launch, Launch.run);
}
