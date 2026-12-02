#+feature using-stmt
package main

import "core:fmt"

P :: struct {
	x, y: f32,
}

Vec :: struct {
	x, y, z: f32,
}

Particle :: struct {
	#soa_split pos: Vec,
	vel:            Vec,
	#soa_split col: [4]u8,
	id:             i64,
}

Nested :: struct {
	#soa_split p: Particle,
	w:            f64,
}

Holder :: struct {
	n:        int,
	using ps: #soa[]P,
}

particle :: proc(i: int) -> Particle {
	f := f32(i)
	return {pos = {f, f + 1, f + 2}, vel = {-f, -f - 1, -f - 2}, col = {u8(i), u8(i + 1), u8(i + 2), u8(i + 3)}, id = i64(i)*10}
}

sum :: proc(xs: []f32) -> (total: f32) {
	for x in xs {
		total += x
	}
	return
}

scale :: proc(using s: #soa[]P, k: f32) -> int {
	for &v in x {
		v *= k
	}
	return len(y)
}

scale_capped :: proc(using c: ^#soa[dynamic; 4]P, k: f32) -> int {
	for &v in y {
		v *= k
	}
	return len(x)
}

set_split :: proc(using p: #soa^#soa[]Particle) {
	pos.y = 50
	col.w = 7
}

sum_x :: proc(v: #soa[]Vec) -> (total: f32) {
	for e in v {
		total += e.x
	}
	return
}

SOA_CONST :: #soa[2]Particle{{{1, 2, 3}, {4, 5, 6}, {7, 8, 9, 10}, 11}, {id = 12}}

g_split := #soa[2]Particle{{pos = {1, 2, 3}, id = 4}, {col = {5, 6, 7, 8}}}

g_stagger: #soa[1024][4]f32

fixed_capacity :: proc() {
	c: #soa[dynamic; 4]P
	fmt.println("fcd", len(c), cap(c))
	append(&c, P{1, 2}, P{3, 4}, P{5, 6})
	ordered_remove(&c, 1)
	fmt.println(len(c), cap(c), c[0], c[1])
	fmt.println(len(c.x), c.x[1], c.y)
	for &x in c.x {
		x += 10
	}
	for v, i in c {
		fmt.println(i, v)
	}
	sl := c[1:]
	fmt.println(len(sl), sl[0])
	fmt.println(scale_capped(&c, 2), c.y)

	lit := #soa[dynamic; 4]P{{1, 2}, {3, 4}}
	fmt.println(len(lit), lit[1], lit.x)
	k := f32(7)
	lit2 := #soa[dynamic; 5]P{2 = {k, k}}
	fmt.println(len(lit2), cap(lit2), lit2[2], lit2.y)
	pc := &lit2
	fmt.println(len(pc.x), pc.x[2])
}

columns :: proc() {
	d: #soa[dynamic]P
	defer delete(d)
	for i in 0..<5 {
		append(&d, P{f32(i), f32(10*i)})
	}
	fmt.println("columns", len(d.x), sum(d.y), d.x)
	d.y[1] = -1
	p := &d.y[2]
	p^ = -2
	fmt.println(d[1], d[2])
	sub := d.x[1:3]
	fmt.println(len(sub), sub[0])
	s := d[3:]
	fmt.println(len(s.x), s.x[0], s.y)
	pd := &d
	fmt.println(len(pd.y), pd.x[4])
	xs, ys := soa_unzip(d[:])
	fmt.println(raw_data(xs) == raw_data(d.x), len(ys))
	empty: #soa[]P
	fmt.println(len(empty.x))
	h := Holder{n = 1, ps = d[:]}
	fmt.println(len(h.x), h.y[1])
	fmt.println(scale(d[:], 2), d.x)
	sum_y: f32
	for i in 0..<len(d.y) {
		sum_y += d.y[i]
	}
	fmt.println(sum_y)
}

split :: proc() {
	s: #soa[4]Particle
	s[1] = particle(1)
	fmt.println("split", s[1].pos, s[1].pos.y, s[1].col, s[1].col.z, s[1].col.wx, s[1].id)
	j := 3
	fmt.println(s[1].col[j])
	j = 0
	fmt.println(s[1].col[j])
	s[2].pos = {10, 20, 30}
	s[2].pos.z += 3
	s[2].col.yx = {1, 2}
	j = 3
	s[2].col[j] = 99
	s[2].col += 1
	fmt.println(s[2])
	for x, k in s[1].col {
		fmt.println(k, x)
	}
	for &x in s[3].col {
		x = 5
	}
	for &e, i in s {
		e.pos.x = f32(i)
	}
	sp := &s[0]
	sp.pos = {1, 1, 1}
	sp.pos.x = 4
	slice := s[:]
	set_split(&slice[3])
	fmt.println(s[0].pos, s[3])

	d: #soa[dynamic]Particle
	defer delete(d)
	for i in 0..<6 {
		append(&d, particle(i))
	}
	append(&d, particle(6), particle(7))
	for v, i in d {
		if v != particle(i) {
			fmt.println("mismatch", i, v)
		}
	}
	fmt.println(len(d), d[7])

	n: #soa[2]Nested
	n[1] = {p = particle(5), w = 1.5}
	n[1].p.pos.z = 30
	n[1].p.col.w = 9
	fmt.println(n[1], n[0])

	fmt.println(SOA_CONST.id, SOA_CONST[0].pos, SOA_CONST[1].id)
	fmt.println(g_split[0], g_split[1])
}

split_views :: proc() {
	fixed: #soa[5]Particle
	for i in 0..<len(fixed) {
		fixed[i] = particle(i)
	}
	fmt.println("views", len(fixed.pos), fixed.pos[2], fixed.col[2], sum_x(fixed.pos), sum_x(fixed.pos[1:3]))
	fixed.pos[1].z = 99
	fixed.pos.x[3] = 42
	fixed.col.w[0] = 7
	fmt.println(fixed[1].pos, fixed[3].pos.x, fixed[0].col)

	d: #soa[dynamic]Particle
	defer delete(d)
	for i in 0..<4 {
		append(&d, particle(i))
	}
	for &v, i in d.pos {
		v.y = f32(i*100)
	}
	pd := &d
	fmt.println(len(pd.pos), pd.pos[3], d[2].pos)

	n: #soa[2]Nested
	n[1] = {p = particle(5), w = 1.5}
	n.p.pos[0].x = 7
	fmt.println(n.p[1].id, n.p.pos[1], n.p.vel[1], n[0].p.pos)

	pos, vel, col, id := soa_unzip(fixed[:])
	fmt.println(len(pos), pos[2], vel[1], col.w[2], id[2])
	xs, ys, zs := soa_unzip(fixed.pos)
	fmt.println(xs[1], ys[1], zs[1])
}

conversions :: proc() {
	a: [3]Particle
	for &v, i in a {
		v = particle(i)
	}
	s := (#soa[3]Particle)(a)
	fmt.println("conv", s[0], s[2])
	back := ([3]Particle)(s)
	fmt.println(back == a)
	ps := [4]P{{1, 2}, {3, 4}, {5, 6}, {7, 8}}
	sp := (#soa[4]P)(ps)
	fmt.println(sp.x, sp.y)
	sp2 := sp
	fmt.println(sp == sp2)
	sp2[1].y = 0
	fmt.println(sp == sp2, ([4]P)(sp2))
}

literals :: proc() {
	k := f32(3)
	s := #soa[]P{{1, 2}, {k, 4}, {5, k}}
	fmt.println("literals", len(s), s[1], s.x, s.y)
	s[0].x = 9
	fmt.println(s[0])
	c := #soa[]P{{1, 2}, {3, 4}}
	fmt.println(len(c), c[1], c.y)
	sparse := #soa[]P{3 = {k, k}}
	fmt.println(len(sparse), sparse[3], sparse[0])
	sl := #soa[]Particle{particle(1), particle(2)}
	fmt.println(len(sl), sl[1], sl.pos[0])
}

stagger :: proc() {
	for i in 0..<len(g_stagger) {
		g_stagger[i] = {f32(i), f32(i)*2, f32(i)*3, f32(i)*4}
	}
	total: f32
	for i in 0..<len(g_stagger) {
		for j in 0..<4 {
			total += g_stagger[i][j]
		}
	}
	j := 2
	g_stagger[5][j] = -1
	fmt.println("stagger", total, g_stagger[5], g_stagger[1023][j], size_of(g_stagger))
	for &v in g_stagger[7] {
		v = 1
	}
	fmt.println(g_stagger[7], g_stagger[8])
	small: #soa[3][3]i32
	for i in 0..<3 {
		for jj in 0..<3 {
			small[i][jj] = i32(i*10 + jj)
		}
	}
	fmt.println(small[2], small[1])
}

main :: proc() {
	fixed_capacity()
	columns()
	split()
	split_views()
	conversions()
	literals()
	stagger()
}
