//! CLI barrel for the zigbase demo executable.
//!
//! Re-exports every public type in `cli/` so the entry point imports through
//! this module rather than reaching for sibling files directly.

const std = @import("std");
const log = std.log.scoped(.zigbase_cli_module);

/// The demo CLI's behavior: greet, and say so on stdout.
pub const Client = @import("client.zig").Client;

// -----------------------------------------------------------------------------
// Unit Tests

test {
    // Nothing here does I/O to trace.
    _ = log;
    std.testing.refAllDecls(@This());
}
