//! An allocator that counts. Wraps another allocator and records every
//! allocation, resize and free, so a gate can assert that a steady state tick
//! allocates nothing at all rather than hoping it does not.
const std = @import("std");

pub const Counter = struct {
    backing: std.mem.Allocator,
    allocations: u64 = 0,
    resizes: u64 = 0,
    remaps: u64 = 0,
    frees: u64 = 0,
    bytes_allocated: u64 = 0,
    /// While armed, every allocation is counted against the budget below.
    armed: bool = false,

    pub fn allocator(self: *Counter) std.mem.Allocator {
        return .{
            .ptr = self,
            .vtable = &.{
                .alloc = alloc,
                .resize = resize,
                .remap = remap,
                .free = free,
            },
        };
    }

    pub fn arm(self: *Counter) void {
        self.allocations = 0;
        self.resizes = 0;
        self.remaps = 0;
        self.frees = 0;
        self.bytes_allocated = 0;
        self.armed = true;
    }

    pub fn disarm(self: *Counter) void {
        self.armed = false;
    }

    pub fn total(self: *const Counter) u64 {
        return self.allocations + self.resizes + self.remaps;
    }

    fn alloc(context: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *Counter = @ptrCast(@alignCast(context));
        if (self.armed) {
            self.allocations += 1;
            self.bytes_allocated += len;
        }
        return self.backing.rawAlloc(len, alignment, ret_addr);
    }

    fn resize(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *Counter = @ptrCast(@alignCast(context));
        if (self.armed) self.resizes += 1;
        return self.backing.rawResize(memory, alignment, new_len, ret_addr);
    }

    fn remap(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *Counter = @ptrCast(@alignCast(context));
        if (self.armed) self.remaps += 1;
        return self.backing.rawRemap(memory, alignment, new_len, ret_addr);
    }

    fn free(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *Counter = @ptrCast(@alignCast(context));
        if (self.armed) self.frees += 1;
        self.backing.rawFree(memory, alignment, ret_addr);
    }
};
