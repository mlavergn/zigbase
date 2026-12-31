//! Barrel for the zigbase iPhone and iPad app (iOS).
//!
//! Re-exports every public type in `phone/` so the entry point imports through
//! this module rather than reaching for sibling files directly. The tests
//! build it over ziggui's core barrel (no SDL); the executable, whose root
//! `main.zig` imports it, over `linkApp`'s app barrel.

const std = @import("std");
const log = std.log.scoped(.zigbase_phone_module);

/// The app's one screen: the greeting, centered.
pub const Window = @import("window.zig").Window;

// -----------------------------------------------------------------------------
// Unit Tests

test {
    // Nothing here does I/O to trace.
    _ = log;
    std.testing.refAllDecls(@This());
}
