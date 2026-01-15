const std = @import("std");

/// Background worker intended to host the libxev event loop.
/// For now it's a minimal thread + queue abstraction to make the cross-thread contract explicit.
pub const AsyncWorker = struct {
    alloc: std.mem.Allocator,
    thread: ?std.Thread = null,
    state: *State,

    pub const State = struct {
        mutex: std.Thread.Mutex = .{},
        cond: std.Thread.Condition = .{},
        stop: bool = false,
        queue: std.ArrayListUnmanaged([]u8) = .{},
    };

    pub fn init(alloc: std.mem.Allocator) !AsyncWorker {
        const st = try alloc.create(State);
        st.* = .{};
        return .{ .alloc = alloc, .state = st };
    }

    pub fn deinit(self: *AsyncWorker) void {
        if (self.thread) |t| t.join();

        self.state.mutex.lock();
        defer self.state.mutex.unlock();
        for (self.state.queue.items) |msg| self.alloc.free(msg);
        self.state.queue.deinit(self.alloc);
        self.alloc.destroy(self.state);
    }

    pub fn start(self: *AsyncWorker) !void {
        self.thread = try std.Thread.spawn(.{}, runThread, .{self.state, self.alloc});
    }

    pub fn enqueue(self: *AsyncWorker, msg: []const u8) !void {
        self.state.mutex.lock();
        defer self.state.mutex.unlock();
        const owned = try self.alloc.dupe(u8, msg);
        try self.state.queue.append(self.alloc, owned);
        self.state.cond.signal();
    }

    pub fn requestStop(self: *AsyncWorker) void {
        self.state.mutex.lock();
        defer self.state.mutex.unlock();
        self.state.stop = true;
        self.state.cond.broadcast();
    }

    fn runThread(st: *State, alloc: std.mem.Allocator) void {
        std.debug.print("async worker started\n", .{});

        while (true) {
            st.mutex.lock();
            while (!st.stop and st.queue.items.len == 0) st.cond.wait(&st.mutex);
            if (st.stop) {
                st.mutex.unlock();
                break;
            }
            const msg = st.queue.orderedRemove(0);
            st.mutex.unlock();

            // TODO: In the real impl this is where we'd push work into libxev.
            std.debug.print("async worker got msg: {s}\n", .{msg});
            alloc.free(msg);
        }

        std.debug.print("async worker stopped\n", .{});
    }
};

