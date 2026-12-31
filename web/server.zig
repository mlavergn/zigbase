const std = @import("std");
const log = std.log.scoped(.zigbase_server);
const zigbase = @import("zigbase");

const builtin = @import("builtin");

/// An HTTP listener that serves the library's greeting.
///
/// Each connection is served by its own task, so one that sends nothing (a
/// browser opens such connections ahead of need) holds up no other, and every
/// response closes its connection. The tasks share only what `init` built,
/// which none of them changes, so there is nothing to lock.
pub const Server = struct {
    const Self = @This();

    /// Buffers for one connection's request head and response.
    const connection_buffer_size = 16 * 1024;

    /// How long the listener rests after a failed accept, so that running out
    /// of file descriptors does not spin it.
    const accept_retry_ms = 100;

    /// Loopback only. A demo server has no business accepting remote traffic,
    /// so this is a compile-time invariant, not something a flag can widen.
    pub const host: []const u8 = "127.0.0.1";

    /// The bottom of the IANA user port range, inclusive: below it needs
    /// privileges.
    pub const min_port: u16 = 1024;
    /// The top of the IANA user port range, inclusive: above it is the
    /// ephemeral range the OS hands out to outbound connections.
    pub const max_port: u16 = 49151;

    /// Allocator for the greeting and the per-request pages; thread-safe.
    allocator: std.mem.Allocator,
    /// IO interface for the listening socket and its streams.
    io: std.Io,
    /// The loopback address and port the listener binds.
    address: std.Io.net.IpAddress,
    /// The library value that builds and owns the greeting.
    base: zigbase.Base,

    /// The greeting every page shows, borrowed from `base` and valid until
    /// `deinit`. Built once in `init` rather than per request: it never changes.
    message: []const u8 = &.{},

    /// Constructs a listener bound to `port` on the loopback address, holding
    /// the greeting its pages show.
    ///
    /// - `allocator`: allocator for the greeting and the per-request pages;
    ///   thread-safe, since connections are served concurrently.
    /// - `io`: IO interface used for the listening socket and its streams.
    /// - `port`: the port to bind, or null to pick one at random so several
    ///   consoles can run side by side without colliding.
    /// - Returns: an initialized `Server`; propagates address-parsing and
    ///   allocation failures.
    pub fn init(allocator: std.mem.Allocator, io: std.Io, port: ?u16) !Self {
        log.debug("{s}:{d} :: {s}", .{ @src().file, @src().line, @src().fn_name });

        // Parsed before `base` exists, so a bad address has nothing to release.
        const address = try std.Io.net.IpAddress.parse(host, port orelse Self.randomPort(io));

        var self = Self{
            .allocator = allocator,
            .io = io,
            .address = address,
            .base = try zigbase.Base.init(allocator),
        };
        errdefer self.base.deinit();
        self.message = try self.base.getMessage("");
        return self;
    }

    /// Releases the listener and the greeting it holds. The socket is owned by
    /// `run` for its duration.
    ///
    /// - `self`: the listener to tear down.
    pub fn deinit(self: *Self) void {
        log.debug("{s}:{d} :: {s}", .{ @src().file, @src().line, @src().fn_name });

        self.base.deinit();
    }

    /// Binds the socket and serves connections until the process is stopped.
    ///
    /// - `self`: the listener supplying the address and allocator.
    /// - `writer`: destination for the startup banner; flushed before serving.
    /// - Returns: never returns normally; propagates bind failures and
    ///   cancelation.
    pub fn run(self: *const Self, writer: *std.Io.Writer) !void {
        log.debug("{s}:{d} :: {s}", .{ @src().file, @src().line, @src().fn_name });

        var listener = try self.address.listen(self.io, .{});
        defer listener.deinit(self.io);

        const url = try self.allocator.print("http://{f}/", .{self.address});
        defer self.allocator.free(url);

        try writer.print("zigbase console listening on {s}\n", .{url});
        try writer.flush();

        // Only once the socket is bound, so the browser cannot beat us to it.
        self.openInBrowser(url);

        var connections: std.Io.Group = .init;
        defer connections.cancel(self.io);

        while (true) {
            const stream = listener.accept(self.io) catch |err| {
                if (err == error.Canceled) {
                    return err;
                }
                log.err("accept failed [{t}]", .{err});
                try self.io.sleep(std.Io.Duration.fromMilliseconds(accept_retry_ms), .awake);
                continue;
            };

            connections.concurrent(self.io, Self.runConnection, .{ self, stream }) catch |err| {
                log.err("connection dropped [{t}]", .{err});
                stream.close(self.io);
            };
        }
    }

    /// Launches the system browser against the console, best effort.
    ///
    /// A demo that makes the operator copy a URL out of the terminal has an
    /// avoidable step in it, and the port is random so there is nothing to
    /// bookmark. Failure is deliberately not fatal: a headless host has no
    /// browser to launch, and the server is perfectly usable without one, so
    /// launch failures are logged, not propagated.
    ///
    /// - `self`: the listener supplying the IO interface.
    /// - `url`: the address to open.
    fn openInBrowser(self: *const Self, url: []const u8) void {
        const argv: []const []const u8 = switch (builtin.os.tag) {
            .macos => &.{ "open", url },
            .windows => &.{ "cmd", "/c", "start", "", url },
            else => &.{ "xdg-open", url },
        };

        var child = std.process.spawn(self.io, .{
            .argv = argv,
            .stdout = .ignore,
            .stderr = .ignore,
        }) catch |err| {
            log.warn("could not launch a browser for {s} [{t}]", .{ url, err });
            return;
        };

        // The launcher exits as soon as it has handed the url off; waiting reaps
        // it rather than leaving a zombie for the lifetime of the server.
        _ = child.wait(self.io) catch |err| {
            log.warn("browser launcher did not exit cleanly [{t}]", .{err});
        };
    }

    /// Serves one connection and closes it: the body of its task.
    ///
    /// - `self`: the listener supplying the IO interface.
    /// - `stream`: the accepted connection, owned by the task.
    fn runConnection(self: *const Self, stream: std.Io.net.Stream) void {
        defer stream.close(self.io);

        self.serveConnection(stream) catch |err| {
            log.err("connection failed [{t}]", .{err});
        };
    }

    /// Serves exactly one request on `stream`, then lets the caller close it.
    ///
    /// - `self`: the listener supplying the IO interface.
    /// - `stream`: the accepted connection.
    /// - Returns: nothing on success; propagates request and response failures.
    fn serveConnection(self: *const Self, stream: std.Io.net.Stream) !void {
        var read_buffer: [connection_buffer_size]u8 = undefined;
        var write_buffer: [connection_buffer_size]u8 = undefined;

        var reader = stream.reader(self.io, &read_buffer);
        var writer = stream.writer(self.io, &write_buffer);

        var http_server = std.http.Server.init(&reader.interface, &writer.interface);
        var request = http_server.receiveHead() catch |err| switch (err) {
            // A browser that opens a speculative connection and closes it is
            // routine, not an error worth reporting.
            error.HttpConnectionClosing => return,
            else => return err,
        };

        try self.handle(&request);
    }

    /// Routes one request to the greeting page or a 404.
    ///
    /// - `self`: the listener supplying the allocator.
    /// - `request`: the received request.
    /// - Returns: nothing on success; propagates response failures.
    fn handle(self: *const Self, request: *std.http.Server.Request) !void {
        const path = Self.pathOf(request.head.target);
        log.debug("{s} {s}", .{ @tagName(request.head.method), path });

        if (!std.mem.eql(u8, path, "/")) {
            return request.respond("not found\n", .{ .status = .not_found, .keep_alive = false });
        }

        return self.respondGreeting(request);
    }

    /// Renders the held greeting as the response body.
    ///
    /// - `self`: the listener supplying the greeting and the allocator.
    /// - `request`: the request to answer.
    /// - Returns: nothing on success; propagates allocation and write failures.
    fn respondGreeting(self: *const Self, request: *std.http.Server.Request) !void {
        const html = try self.renderOwned(self.message);
        defer self.allocator.free(html);

        return request.respond(html, .{
            .keep_alive = false,
            .extra_headers = &.{
                .{ .name = "content-type", .value = "text/html; charset=utf-8" },
            },
        });
    }

    /// Wraps `message` in the demo page, transferring the result to the caller.
    ///
    /// Unlike `Base.getMessage`, which lends out a buffer it keeps, this hands
    /// over responsibility for the release: the page is built per request and
    /// there is nothing on the listener worth keeping it alive for.
    ///
    /// - `self`: the listener supplying the allocator.
    /// - `message`: the greeting to display, as text: its markup is escaped.
    /// - Returns: an HTML document the caller frees with the listener's
    ///   allocator; propagates allocation failure.
    fn renderOwned(self: *const Self, message: []const u8) ![]u8 {
        const escaped = try self.escapeOwned(message);
        defer self.allocator.free(escaped);

        return self.allocator.print(
            \\<!doctype html>
            \\<html lang="en">
            \\<head><meta charset="utf-8"><title>zigbase</title></head>
            \\<body><h1>{s}</h1></body>
            \\</html>
            \\
        , .{escaped});
    }

    /// Escapes HTML's special characters, so `text` shows as itself in an
    /// element or a quoted attribute.
    ///
    /// - `self`: the listener supplying the allocator.
    /// - `text`: the text to escape.
    /// - Returns: the escaped text, which the caller frees with the listener's
    ///   allocator; propagates allocation failure.
    fn escapeOwned(self: *const Self, text: []const u8) ![]u8 {
        var escaped: std.ArrayList(u8) = .empty;
        errdefer escaped.deinit(self.allocator);

        for (text) |char| {
            try escaped.appendSlice(self.allocator, switch (char) {
                '&' => "&amp;",
                '<' => "&lt;",
                '>' => "&gt;",
                '"' => "&quot;",
                '\'' => "&#39;",
                else => &.{char},
            });
        }
        return escaped.toOwnedSlice(self.allocator);
    }

    /// Picks a port uniformly-ish from the user range.
    ///
    /// `io.random` is the seeded generator, not `randomSecure`: the port only
    /// has to be unlikely to collide, and nothing about it is a secret.
    ///
    /// - `io`: IO interface supplying the entropy.
    /// - Returns: a port in `min_port...max_port`.
    fn randomPort(io: std.Io) u16 {
        var bytes: [2]u8 = undefined;
        io.random(&bytes);

        const span: u32 = @as(u32, max_port) - min_port + 1;
        const value: u32 = std.mem.readInt(u16, &bytes, .little);
        return @intCast(min_port + value % span);
    }

    /// Strips the query string from a request target.
    ///
    /// - `target`: the raw request target.
    /// - Returns: the path portion, borrowed from `target`.
    fn pathOf(target: []const u8) []const u8 {
        const split = std.mem.findScalar(u8, target, '?') orelse return target;
        return target[0..split];
    }
};

// -----------------------------------------------------------------------------
// Unit Tests

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(Server);
}

test "server strips the query from a target" {
    try std.testing.expectEqualStrings("/", Server.pathOf("/"));
    try std.testing.expectEqualStrings("/", Server.pathOf("/?a=b"));
    try std.testing.expectEqualStrings("/favicon.ico", Server.pathOf("/favicon.ico"));
}

test "server renders the greeting into the page" {
    const allocator = std.testing.allocator;

    var server = try Server.init(allocator, std.testing.io, 0);
    defer server.deinit();

    const html = try server.renderOwned(zigbase.test_greeting);
    defer allocator.free(html);

    try std.testing.expect(std.mem.containsAtLeast(u8, html, 1, "<h1>Hello Zig</h1>"));
}

test "server escapes markup in the message" {
    const allocator = std.testing.allocator;

    var server = try Server.init(allocator, std.testing.io, 0);
    defer server.deinit();

    const html = try server.renderOwned("<b a=\"1\" c='2'>&");
    defer allocator.free(html);

    try std.testing.expect(std.mem.containsAtLeast(u8, html, 1, "<h1>&lt;b a=&quot;1&quot; c=&#39;2&#39;&gt;&amp;</h1>"));
}

test "server holds the default greeting" {
    var server = try Server.init(std.testing.allocator, std.testing.io, 0);
    defer server.deinit();

    try std.testing.expectEqualStrings("Hello " ++ zigbase.Base.default_subject, server.message);
}

test "server defaults to a port in the user range" {
    var server = try Server.init(std.testing.allocator, std.testing.io, null);
    defer server.deinit();

    const port = server.address.getPort();
    try std.testing.expect(port >= Server.min_port);
    try std.testing.expect(port <= Server.max_port);
}

test "server binds the port it is given" {
    var server = try Server.init(std.testing.allocator, std.testing.io, 8080);
    defer server.deinit();

    try std.testing.expectEqual(@as(u16, 8080), server.address.getPort());
}
