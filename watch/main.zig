const std = @import("std");
const log = std.log.scoped(.zigbase_watch_main);
const mod = @import("module.zig");

const builtin = @import("builtin");
const ziggui = @import("ziggui");

/// Log configuration for the app.
pub const std_options: std.Options = .{
    .log_level = if (builtin.mode == .debug) .debug else .warn,
};

/// The app's life inside the C runtime's `main`.
const Launch = struct {
    const Self = @This();

    /// Shows the window over the whole screen until watchOS ends the app.
    ///
    /// - Returns: nothing; propagates allocation and start-up failures.
    fn show() !void {
        const allocator = std.heap.smp_allocator;
        var threaded = std.Io.Threaded.init(allocator, .{});
        defer threaded.deinit();
        var window = try mod.Window.init(allocator);
        defer window.deinit();

        try ziggui.WatchApp.run(allocator, threaded.io(), mod.Window, &window, .{}, mod.Window.body);
    }
};

/// Entry point for the zigbase Apple Watch app.
///
/// Exported for the C runtime rather than a Zig `main`: watchOS lets an app
/// draw only through SwiftUI, so this is a library `swiftc` links with
/// ziggui's one SwiftUI view (`linkWatchApp`), and it makes for itself the
/// allocator and IO a Zig `main` is handed. Everything the screen shows lives
/// in `mod.Window` so it stays reachable from the unit test suite.
///
/// - Returns: 1 when the app could not start; otherwise it never returns.
export fn main() c_int {
    log.debug("{s}:{d} :: {s}", .{ @src().file, @src().line, @src().fn_name });

    Launch.show() catch |err| {
        log.err("the app stopped [{t}]", .{err});
        return 1;
    };
    return 0;
}
