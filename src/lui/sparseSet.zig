const std = @import("std");

// default sparse set with usize for the key type
pub fn SparseSet(comptime DataT: type) type {
    return SparseSetExt(DataT, usize, u16);
}

pub fn SparseSetExt(comptime DataT: type, comptime KeyT: type, comptime GenerationT: type) type {
    assertIntegerType(KeyT);
    assertIntegerType(GenerationT);

    const SignedKeyT = @Type(.{
        .int = .{
            .bits = @bitSizeOf(KeyT),
            .signedness = .signed,
        },
    });

    return struct {
        const This = @This();

        const FREE_SENTINEL = std.math.maxInt(KeyT);

        pub const Key = struct {
            key: KeyT,
            gen: GenerationT,
        };

        // const FreeNode = union(enum) {
        //     free: usize,
        //     occupied: usize,
        // };

        const Index = struct {
            value: SignedKeyT,

            inline fn isOccupied(this: @This()) bool {
                return this.value >= 0;
            }

            inline fn occupiedAddr(this: @This()) KeyT {
                std.debug.assert(this.isOccupied());
                return @intCast(this.value);
            }

            inline fn freeAddr(this: @This()) KeyT {
                std.debug.assert(!this.isOccupied());
                return @as(KeyT, @bitCast(-this.value - 1));
            }

            inline fn makeOccupied(value: KeyT) @This() {
                return .{
                    .value = @intCast(value),
                };
            }

            inline fn makeFree(value: KeyT) @This() {
                return .{
                    .value = -@as(SignedKeyT, @bitCast(value)) - 1,
                };
            }
        };

        denseItems: std.ArrayList(DataT),
        backMap: std.ArrayList(usize),
        sparseItems: std.ArrayList(Index),
        sparseGenerations: std.ArrayList(GenerationT),
        freeHead: KeyT,
        allocator: std.mem.Allocator,

        pub fn init(allocator: std.mem.Allocator) This {
            return .{
                .denseItems = std.ArrayList(DataT).empty,
                .backMap = std.ArrayList(usize).empty,
                .sparseItems = std.ArrayList(Index).empty,
                .sparseGenerations = std.ArrayList(GenerationT).empty,
                .freeHead = FREE_SENTINEL,
                .allocator = allocator,
            };
        }

        pub fn deinit(this: *This) void {
            this.denseItems.deinit(this.allocator);
            this.sparseItems.deinit(this.allocator);
            this.sparseGenerations.deinit(this.allocator);
            this.backMap.deinit(this.allocator);
        }

        pub inline fn allItems(this: *const This) []DataT {
            return this.denseItems.items;
        }

        pub inline fn len(this: *const This) usize {
            return this.denseItems.items.len;
        }

        pub fn append(this: *This, item: DataT) !Key {
            const denseIndex = this.denseItems.items.len;
            try this.denseItems.append(this.allocator, item);
            errdefer _ = this.denseItems.pop();

            try this.backMap.append(this.allocator, 0);
            errdefer _ = this.backMap.pop();

            const sparseKey = if (this.freeHead != FREE_SENTINEL) EXISTING_SLOT: {
                switch (this.sparseItems.items[this.freeHead].isOccupied()) {
                    false => {
                        const nextIndex = this.sparseItems.items[this.freeHead].freeAddr();
                        const free = this.freeHead;
                        this.freeHead = nextIndex;
                        break :EXISTING_SLOT free;
                    },
                    true => unreachable, // same as debug assert
                }
            } else NEW_SLOT: {
                const sparseIdx = this.sparseItems.items.len;

                try this.sparseItems.append(this.allocator, Index.makeFree(0));
                errdefer _ = this.sparseItems.pop();

                try this.sparseGenerations.append(this.allocator, 0);
                errdefer _ = this.sparseGenerations.pop();

                break :NEW_SLOT sparseIdx;
            };

            this.sparseItems.items[sparseKey] = Index.makeOccupied(denseIndex);
            this.sparseGenerations.items[sparseKey] += 1;
            this.backMap.items[denseIndex] = sparseKey;

            return .{
                .key = @intCast(sparseKey),
                .gen = this.sparseGenerations.items[sparseKey],
            };
        }

        pub fn erase(this: *This, key: Key) void {
            if (this.denseItems.items.len == 0) return;
            std.debug.assert(key.key < this.sparseItems.items.len);

            const denseKey = this.sparseItems.items[key.key];
            std.debug.assert(denseKey.isOccupied());

            const denseIndex = denseKey.occupiedAddr();
            std.debug.assert(denseIndex < this.denseItems.items.len);

            // if it's the last item then we just pop, no need to swap
            if (denseIndex == this.denseItems.items.len - 1) {
                // I'm confused in this block (all the way to the return)
                // TODO: come back and rethink this
                // if (this.freeHead != FREE_SENTINEL) {
                //     this.sparseItems.items[key.key] = Index.makeFree(this.freeHead);
                //     this.freeHead = key.key;
                // }

                this.sparseItems.items[key.key] = Index.makeFree(this.freeHead);
                this.freeHead = key.key;

                _ = this.denseItems.pop();
                _ = this.backMap.pop();
                return;
            }

            this.popAndSwap(key);
        }

        /// returns a pointer to the data that is only valid while nothing is modified
        /// in the set. If the set is modified the pointer may become invalidated and the object
        /// will need to be re-updated.
        pub fn get(this: *This, key: Key) ?*DataT {
            if (key.key >= this.sparseItems.items.len) return null;
            if (key.gen != this.sparseGenerations.items[key.key]) return null;
            if (!this.sparseItems.items[key.key].isOccupied()) return null;

            return &this.denseItems.items[this.sparseItems.items[key.key].occupiedAddr()];
        }

        // inputs the key of the item being removed.
        // swaps the last valid item into the new slot to remove the hole
        // updates the sparseMap pointing to the dense item
        fn popAndSwap(this: *This, key: Key) void {
            std.debug.assert(this.denseItems.items.len > 0);

            const removedSparseIndex = key.key;
            const removedDenseIndex = this.sparseItems.items[removedSparseIndex];
            const liveDenseIndex = this.denseItems.items.len - 1;
            const liveSparseIndex = this.sparseIndexOf(liveDenseIndex);

            std.debug.assert(removedDenseIndex.isOccupied());

            this.denseItems.items[removedDenseIndex.occupiedAddr()] = this.denseItems.items[liveDenseIndex];
            this.backMap.items[removedDenseIndex.occupiedAddr()] = this.backMap.items[liveDenseIndex];

            this.sparseItems.items[liveSparseIndex] = removedDenseIndex;
            // TODO: Fix this, this needs to update FreeHead and not use null
            this.sparseItems.items[removedSparseIndex] = Index.makeFree(this.freeHead);
            this.freeHead = removedSparseIndex;
            // generations doesn't get reset so that we can validate existing references

            _ = this.denseItems.pop();
            _ = this.backMap.pop();
        }

        inline fn sparseIndexOf(this: *This, denseIndex: usize) usize {
            return this.backMap.items[denseIndex];
        }
    };
}

fn assertIntegerType(comptime Type: type) void {
    comptime {
        const keyInfo = @typeInfo(Type);
        switch (keyInfo) {
            .int, .comptime_int => {},
            else => @compileError("Sparse Set Key must be an integer type"),
        }
    }
}

test "SparseSet" {
    std.debug.print("Sparse Set tests\n", .{});

    const Payload = struct { a: f32, b: f32 };
    const Set = SparseSet(Payload);

    var set = Set.init(std.testing.allocator);

    const objKey = try set.append(.{ .a = 2, .b = 3 });

    std.debug.print("Key: {}\n", .{objKey});

    const objKey2 = try set.append(.{ .a = 4, .b = 6 });
    const objKey3 = try set.append(.{ .a = 5, .b = 7 });
    _ = objKey3;

    set.erase(objKey2);

    std.debug.print("Set now contains {} items\n", .{set.denseItems.items.len});

    const objKey4 = try set.append(.{ .a = 1, .b = 2 });

    std.debug.print("Key4: {}\n", .{objKey4});

    try std.testing.expectEqual(1, objKey4.key);
    try std.testing.expectEqual(2, objKey4.gen);
    try std.testing.expectEqual(3, set.denseItems.items.len);

    const inst4 = set.get(objKey4) orelse return error.KeyNotFound;

    try std.testing.expectEqual(1, inst4.a);
    try std.testing.expectEqual(2, inst4.b);

    inst4.* = .{ .a = 10, .b = 11 };

    const ref = set.get(objKey4) orelse return error.KeyNotFound;

    try std.testing.expectEqual(ref.*, Payload{ .a = 10, .b = 11 });

    set.deinit();
    std.debug.print("Sparse Set tests passed\n", .{});
}

// when slot is free it points to sparse array not dense array
// when slot is occupied it points to dense array.
// GEN 0
// [a] [b] [d] [c]
// [0] [1] [3] [2]
// FH: 0XFF...
//
// erase(a)
//
// GEN 1
// [c] [b] [d] [?]
// [0xFF...] [1] [3] [2]
// FH: 0
//
// erase(b)
// GEN 2
// [c] [d] [?] [?]
// [0xFF...] [-1] [0]
