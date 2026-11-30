//! Library barrel for zigbase.
//!
//! Re-exports every public type in `src/` so sibling files and consumers
//! import through this module rather than reaching for each other directly.

const std = @import("std");
const log = std.log.scoped(.zigbase_module);
const builtin = @import("builtin");

/// Whether this is a debug build.
pub const is_debug = builtin.mode == .debug;

/// The template's placeholder feature: it builds greeting strings.
pub const Base = @import("base.zig").Base;

// -----------------------------------------------------------------------------
// Test Fixtures
//
// Shared by the unit tests across this module so every file greets the same
// subject and asserts against the same rendering of it.

/// The subject the tests greet.
pub const test_subject: []const u8 = "Zig";

/// The greeting `test_subject` is expected to produce.
pub const test_greeting: []const u8 = "Hello Zig";

// -----------------------------------------------------------------------------
// Unit Tests

test {
    // Nothing here does I/O to trace.
    _ = log;
    std.testing.refAllDecls(@This());
}
