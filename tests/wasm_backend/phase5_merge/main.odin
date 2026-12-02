package phase5_merge

import "base:intrinsics"
import "base:runtime"
import "core:fmt"
import "core:simd"

Large :: struct {
	values: [64]u32,
	tag:    u8,
}

Node :: struct {
	items: [dynamic]Node,
	v:     int,
}

Tile :: struct {
	name: string,
}

Tile_Ground :: struct {
	using tile: Tile,
	prop:       int,
}

Named :: struct {
	a: int,
	using sub: Tile,
}

global_tile: Tile = Tile_Ground{name = "ground", prop = 3}
CONST_TILE: Tile : Tile_Ground{name = "const", prop = 4}

bump :: proc(l: ^Large) -> u8 {
	l.tag += 100
	return l.tag
}

@(deferred_in = deferred_end)
deferred_begin :: proc(p: ^Large, v: Large) {
	p.tag = 3
}

deferred_end :: proc(p: ^Large, v: Large) {
	fmt.println("deferred", p.tag, v.tag)
}

caller_text :: proc(x: string, e := #caller_expression(x)) {
	fmt.println(e)
}

type_info :: proc() {
	ti := type_info_of(int)
	p, ok := ti.variant.(^runtime.Type_Info_Integer)
	fmt.println(ok, rawptr(p) == rawptr(ti), p.signed, p.size)

	named := type_info_of(Named)
	n := named.variant.(^runtime.Type_Info_Named)
	fmt.println(n.name, n.pkg)
	s := runtime.type_info_base(named).variant.(^runtime.Type_Info_Struct)
	for i in 0 ..< s.field_count {
		fmt.println(s.names[i], s.offsets[i], s.field_flags[i])
	}

	#partial switch v in runtime.type_info_base(type_info_of([4]f32)).variant {
	case ^runtime.Type_Info_Array:
		fmt.println("array", v.count, v.elem_size)
	}
	fmt.println(Named{a = 1, sub = {name = "x"}}, typeid_of(Large))
}

multi_assign :: proc() {
	a, b := Large{tag = 1}, Large{tag = 2}
	a, _ = b, bump(&b)
	fmt.println(a.tag, b.tag)

	x, y := b, bump(&b)
	fmt.println(x.tag, y, b.tag)

	c, d := Large{tag = 1}, Large{tag = 2}
	v: any
	v, c = c, d
	fmt.println((^Large)(v.data).tag, c.tag)

	e := Large{tag = 1}
	{
		deferred_begin(&e, e)
	}
}

swizzles :: proc() {
	a := [8]f32{1, 2, 3, 4, 5, 6, 7, 8}
	swizzle(a, 7, 6, 5, 4, 3, 2, 1, 0) = a
	fmt.println(a)
	swizzle(a, 7, 6, 5, 4, 3, 2, 1, 0) += 100
	fmt.println(a)

	b := [2]i32{1, 2}
	swizzle(b, 0, 1, 0, 1, 0) += {10, 20, 30, 40, 50}
	fmt.println(b)

	c := [6]i32{1, 2, 3, 4, 5, 6}
	swizzle(c, 5, 0, 5) *= {2, 3, 4}
	fmt.println(c)
}

ranges :: proc() {
	root: Node
	append(&root.items, Node{v = 1}, Node{v = 2}, Node{v = 3})
	h := &root.items[0]
	h.items = root.items
	n := 0
	for &x in h.items {
		x = {}
		n += 1
	}
	fmt.println(n)
	delete(root.items)

	items: [dynamic]int
	append(&items, 1, 2, 3)
	n = 0
	for x in items {
		if x == 3 {
			append(&items, 100)
		}
		n += 1
	}
	fmt.println(n)
	delete(items)

	fixed: [dynamic; 8]int
	append(&fixed, 1, 2, 3, 4, 5)
	n = 0
	for &x in fixed {
		x += 1
		n += 1
		if n == 2 {
			fixed = {}
		}
	}
	fmt.println(n)

	arr := [4]int{1, 2, 3, 4}
	seen: [4]int
	for v, j in arr {
		if j == 0 {
			arr[2] = 99
		}
		seen[j] = v
	}
	fmt.println(seen)
}

fixed_point :: proc() {
	fmt.println(intrinsics.fixed_point_div_sat(i32(1 << 29), i32(3 << 28), 31))
	fmt.println(intrinsics.fixed_point_div_sat(u32(max(u32) - 3), u32(1 << 31), 32))
	fmt.println(intrinsics.fixed_point_mul_sat(u64(5 << 61), u64(566489329403328680), 61))
	fmt.println(intrinsics.fixed_point_mul(i64(-7), i64(3), 0))
	xs := [?]i32{-7, 7, 100, -100, max(i32), min(i32) + 1, 1, -1}
	for x in xs {
		for y in xs {
			fmt.println(x, y, intrinsics.fixed_point_mul(x, y, 4), intrinsics.fixed_point_mul_sat(x, y, 4), intrinsics.fixed_point_div(x, y, 4), intrinsics.fixed_point_div_sat(x, y, 4))
			fmt.println(intrinsics.fixed_point_mul(i64(x) << 20, i64(y) << 20, 16), intrinsics.fixed_point_div(i64(x) << 20, i64(y), 16), intrinsics.fixed_point_div_sat(i64(x) << 40, i64(y), 30), intrinsics.fixed_point_mul_sat(i64(x) << 30, i64(y) << 30, 3))
			fmt.println(intrinsics.fixed_point_mul(u16(x), u16(y), 8), intrinsics.fixed_point_div_sat(u8(x), u8(y), 3), intrinsics.fixed_point_div(i8(x), i8(y), 2))
		}
	}
}

simd_lanes :: proc() {
	a := #simd[4]i32{1, 2, 3, 4}
	b := #simd[4]i32{5, 6, 7, 8}
	fmt.println(simd.odd_even(a, b))
	fmt.println(intrinsics.simd_lanes_shift_left(a, 1), intrinsics.simd_lanes_shift_right(a, 1))
	fmt.println(intrinsics.simd_lanes_shift_left(a, 0), intrinsics.simd_lanes_shift_right(a, 4))
	fmt.println(intrinsics.simd_lanes_rotate_left(a, 1), intrinsics.simd_lanes_rotate_right(a, 3))
}

main :: proc() {
	type_info()
	multi_assign()
	swizzles()
	ranges()
	fixed_point()
	simd_lanes()

	local := CONST_TILE
	fmt.println(global_tile.name, local.name)
	caller_text("0123456789012345678901234567890123456789")
	fmt.println(intrinsics.read_cycle_counter() >= 0)

	for bias in -2 ..= 2 {
		list := []int{0, 1, 3}
		for v, i in list {
			list[i] = v + bias
		}
		fmt.println(list)
	}

	wide_a, wide_b := u128(1) << 100, u128(7)
	signed_a, signed_b := i128(-5), i128(3)
	fmt.println(max(wide_a, wide_b), min(wide_a, wide_b), max(signed_a, signed_b), min(signed_a, signed_b, i128(-9)))
}
