const std = @import("std");
const zqlite = @import("zqlite");
const zug = @import("zug");

const migrations = [_]zug.Migration{
    .{ .id = "001_initial", .name = "create users", .sql =
    \\CREATE TABLE users (
    \\  id INTEGER PRIMARY KEY,
    \\  name TEXT NOT NULL
    \\);
    \\CREATE INDEX idx_users_name ON users(name);
    },
    .{
        .id = "002_seed",
        .name = "seed user",
        .up = seedUser,
    },
};

test "zqlite run applies and skips migrations" {
    var conn = try zqlite.open(":memory:", zqlite.OpenFlags.Create | zqlite.OpenFlags.ReadWrite);
    defer conn.close();

    try zug.sqlite.run(std.testing.allocator, &conn, &migrations, .{});
    try expectCounts(conn, 2, 1);

    try zug.sqlite.run(std.testing.allocator, &conn, &migrations, .{});
    try expectCounts(conn, 2, 1);
}

test "checksum drift fails after migration is applied" {
    var conn = try zqlite.open(":memory:", zqlite.OpenFlags.Create | zqlite.OpenFlags.ReadWrite);
    defer conn.close();

    try zug.sqlite.run(std.testing.allocator, &conn, &migrations, .{});

    const changed = [_]zug.Migration{
        .{ .id = "001_initial", .name = "create users", .sql =
        \\CREATE TABLE users (
        \\  id INTEGER PRIMARY KEY,
        \\  name TEXT NOT NULL,
        \\  email TEXT
        \\);
        },
    };

    try std.testing.expectError(
        zug.Error.ChecksumMismatch,
        zug.sqlite.run(std.testing.allocator, &conn, &changed, .{}),
    );
}

test "dirty migration blocks future runs" {
    var conn = try zqlite.open(":memory:", zqlite.OpenFlags.Create | zqlite.OpenFlags.ReadWrite);
    defer conn.close();

    const broken = [_]zug.Migration{.{
        .id = "001_broken",
        .name = "broken",
        .sql = "CREATE TABLE broken (id INTEGER PRIMARY KEY); SELECT * FROM missing_table;",
    }};

    try std.testing.expectError(
        error.Error,
        zug.sqlite.run(std.testing.allocator, &conn, &broken, .{}),
    );

    try std.testing.expectError(
        zug.Error.DirtyMigration,
        zug.sqlite.run(std.testing.allocator, &conn, &broken, .{}),
    );
}

test "duplicate migration ids fail before applying" {
    var conn = try zqlite.open(":memory:", zqlite.OpenFlags.Create | zqlite.OpenFlags.ReadWrite);
    defer conn.close();

    const duplicate = [_]zug.Migration{
        .{ .id = "001", .sql = "CREATE TABLE a (id INTEGER PRIMARY KEY);" },
        .{ .id = "001", .sql = "CREATE TABLE b (id INTEGER PRIMARY KEY);" },
    };

    try std.testing.expectError(
        zug.Error.DuplicateMigrationId,
        zug.sqlite.run(std.testing.allocator, &conn, &duplicate, .{}),
    );
}

test "invalid migration table identifier fails before applying" {
    var conn = try zqlite.open(":memory:", zqlite.OpenFlags.Create | zqlite.OpenFlags.ReadWrite);
    defer conn.close();

    try std.testing.expectError(
        zug.Error.InvalidIdentifier,
        zug.sqlite.run(std.testing.allocator, &conn, &migrations, .{ .table_name = "bad-name" }),
    );
}

fn seedUser(ctx: zug.Context) !void {
    try ctx.exec("INSERT INTO users (name) VALUES ('alice')");
}

fn expectCounts(conn: zqlite.Conn, expected_migrations: i64, expected_users: i64) !void {
    try expectCount(conn, "SELECT COUNT(*) FROM zug_migrations WHERE dirty = 0", expected_migrations);
    try expectCount(conn, "SELECT COUNT(*) FROM users", expected_users);
}

fn expectCount(conn: zqlite.Conn, sql: []const u8, expected: i64) !void {
    var rows = try conn.rows(sql, .{});
    defer rows.deinit();
    const row = rows.next() orelse return error.MissingCount;
    try std.testing.expectEqual(expected, row.int(0));
}
