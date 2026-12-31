//! Barrel for the zigbase Apple Watch app (watchOS).
//!
//! Re-exports every public type in `watch/` so the entry point imports through
//! this module rather than reaching for sibling files directly. The tests
//! and the app both build it over ziggui's core barrel: watchOS has no SDL.

const std = @import("std");
const log = std.log.scoped(.zigbase_watch_module);

/// The app's one screen: the greeting, centered.
pub const Window = @import("window.zig").Window;

// -----------------------------------------------------------------------------
// Unit Tests

test {
    // Nothing here does I/O to trace.
    _ = log;
    std.testing.refAllDecls(@This());
}
