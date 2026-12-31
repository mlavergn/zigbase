const std = @import("std");
const log = std.log.scoped(.zigbase_client);
const zigbase = @import("zigbase");

/// The one thing the demo CLI does: greet, and say so on stdout.
///
/// Everything the executable does lives here rather than in `main`, so the
/// whole behavior stays reachable from the unit tests below.
pub const Client = struct {
    const Self = @This();

    /// Allocator for the greeting the client renders.
    allocator: std.mem.Allocator,
    /// IO interface, held for the operations a real client would need.
    io: std.Io,

    /// Constructs a client bound to the process capabilities.
    ///
    /// - `allocator`: allocator for the greeting the client renders.
    /// - `io`: IO interface, held for the operations a real client would need.
    /// - Returns: an initialized `Client`; the error union is the lifecycle
    ///   convention's, and its empty set says this cannot fail.
    pub fn init(allocator: std.mem.Allocator, io: std.Io) error{}!Self {
        log.debug("{s}:{d} :: {s}", .{ @src().file, @src().line, @src().fn_name });

        const self = Self{ .allocator = allocator, .io = io };
        return self;
    }

    /// Releases the client. The message belongs to the `zigbase.Base` that made it
    /// and is released with it.
    ///
    /// - `self`: the client to tear down.
    pub fn deinit(self: *Self) void {
        log.debug("{s}:{d} :: {s}", .{ @src().file, @src().line, @src().fn_name });

        _ = self;
    }

    /// Greets the subject named on the command line and writes the result.
    ///
    /// - `self`: the client supplying the allocator.
    /// - `writer`: destination for the greeting; flushed before returning.
    /// - `args`: the full argument vector, program name included.
    /// - Returns: nothing on success; propagates allocation and write failures.
    pub fn run(self: *Self, writer: *std.Io.Writer, args: []const [:0]const u8) !void {
        log.debug("{s}:{d} :: {s}", .{ @src().file, @src().line, @src().fn_name });

        var base = try zigbase.Base.init(self.allocator);
        defer base.deinit();

        const subject: []const u8 = if (args.len > 1) args[1] else "";

        const message = try base.getMessage(subject);

        try writer.print("{s}\n", .{message});
        try writer.flush();
    }
};

// -----------------------------------------------------------------------------
// Unit Tests

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(Client);
}

test "client greets the subject from the argument vector" {
    const allocator = std.testing.allocator;

    var client = try Client.init(allocator, std.testing.io);
    defer client.deinit();

    var output = std.Io.Writer.Allocating.init(allocator);
    defer output.deinit();

    try client.run(&output.writer, &.{ "zbase", "Zig" });
    try std.testing.expectEqualStrings(zigbase.test_greeting ++ "\n", output.written());
}

test "client greets the world when given no subject" {
    const allocator = std.testing.allocator;

    var client = try Client.init(allocator, std.testing.io);
    defer client.deinit();

    var output = std.Io.Writer.Allocating.init(allocator);
    defer output.deinit();

    try client.run(&output.writer, &.{"zbase"});
    try std.testing.expectEqualStrings("Hello " ++ zigbase.Base.default_subject ++ "\n", output.written());
}
