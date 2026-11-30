//! Web barrel for the zigbase console executable.
//!
//! Re-exports every public type in `web/` so the entry point imports through
//! this module rather than reaching for sibling files directly.

const std = @import("std");
const log = std.log.scoped(.zigbase_web_module);

/// The console's single-threaded HTTP listener.
pub const Server = @import("server.zig").Server;

// -----------------------------------------------------------------------------
// Unit Tests

test {
    // Nothing here does I/O to trace.
    _ = log;
    std.testing.refAllDecls(@This());
}
