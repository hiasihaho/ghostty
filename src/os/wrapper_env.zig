//! Undo a launcher wrapper's environment for processes the USER runs.
//!
//! A launcher that wraps the host app — a Nix wrapper (wrapGAppsHook,
//! nixGL), an AppImage — sets variables the APP needs (Mesa vendor files,
//! GIO modules, XDG_DATA_DIRS) that the user's own programs must not
//! inherit: a host program started from a terminal would otherwise load the
//! wrapper's Mesa against the host's libraries. Convention (cmux-adw):
//!
//!   CMUX_WRAPPER_ENV       ':'-separated names the launcher changed
//!   CMUX_HOST_ENV_<NAME>   a name's value before the launcher; absent when
//!                          the name was unset
//!
//! `restoreHost` puts each listed name back (or removes it) and drops the
//! bookkeeping. The app's own environment is left alone — its GPU and
//! network child processes need the wrapper's values. Applied to terminal
//! children (gtk Surface.defaultTermioEnv) and to `open` (xdg-open). cmux
//! applies the same rule to its VTE panes.
const std = @import("std");

pub const list_key = "CMUX_WRAPPER_ENV";
pub const host_prefix = "CMUX_HOST_ENV_";

pub fn restoreHost(alloc: std.mem.Allocator, env: *std.process.EnvMap) !void {
    if (env.get(list_key)) |list_value| {
        // Copy: the loop mutates the map that owns list_value.
        const list = try alloc.dupe(u8, list_value);
        defer alloc.free(list);
        var names = std.mem.splitScalar(u8, list, ':');
        while (names.next()) |name| {
            if (name.len == 0) continue;
            const key = try std.fmt.allocPrint(alloc, host_prefix ++ "{s}", .{name});
            defer alloc.free(key);
            if (env.get(key)) |host| {
                // put() copies; host stays valid until key is removed below.
                try env.put(name, host);
            } else {
                env.remove(name);
            }
        }
        env.remove(list_key);
    }

    // Drop every bookkeeping entry, listed or not.
    var stale: std.ArrayListUnmanaged([]const u8) = .empty;
    defer {
        for (stale.items) |k| alloc.free(k);
        stale.deinit(alloc);
    }
    var it = env.iterator();
    while (it.next()) |entry| {
        if (std.mem.startsWith(u8, entry.key_ptr.*, host_prefix)) {
            try stale.append(alloc, try alloc.dupe(u8, entry.key_ptr.*));
        }
    }
    for (stale.items) |k| env.remove(k);
}

test "restoreHost restores, unsets and drops the bookkeeping" {
    const testing = std.testing;
    const alloc = testing.allocator;
    var env = std.process.EnvMap.init(alloc);
    defer env.deinit();
    try env.put("A", "from-wrapper");
    try env.put("B", "from-wrapper");
    try env.put("KEEP", "untouched");
    try env.put(list_key, "A:B");
    try env.put(host_prefix ++ "A", "from-host");
    try env.put(host_prefix ++ "STRAY", "x");

    try restoreHost(alloc, &env);

    try testing.expectEqualStrings("from-host", env.get("A").?);
    try testing.expect(env.get("B") == null);
    try testing.expectEqualStrings("untouched", env.get("KEEP").?);
    try testing.expect(env.get(list_key) == null);
    try testing.expect(env.get(host_prefix ++ "A") == null);
    try testing.expect(env.get(host_prefix ++ "STRAY") == null);
}

test "restoreHost is a no-op without a wrapper" {
    const testing = std.testing;
    const alloc = testing.allocator;
    var env = std.process.EnvMap.init(alloc);
    defer env.deinit();
    try env.put("A", "plain");
    try restoreHost(alloc, &env);
    try testing.expectEqualStrings("plain", env.get("A").?);
    try testing.expectEqual(@as(u32, 1), env.count());
}
