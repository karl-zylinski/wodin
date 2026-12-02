# The wasm backend

This fork of Odin has a second code generator: `-backend:wasm` emits a
WebAssembly module directly from the checked program, with no LLVM and no
linker, for the `freestanding_wasm32`, `js_wasm32` and `wasi_wasm32` targets.
The compiler itself can be built without LLVM and as a WASI module, which is
how the [Karl2D Playground](https://karl2d.com/playground) compiles Odin in the
browser. Everything else in the repository is upstream Odin, kept in sync with
`odin-lang/Odin` master; this document is what someone needs to keep it that
way.

## What is where

The backend is `src/wasm_backend*.cpp`, about 20,000 lines, included from
`src/main.cpp` as one unit like the rest of the compiler:

| File | What it does |
|---|---|
| `wasm_backend.hpp` | The data structures: module, procedure, values, the instruction set |
| `wasm_backend.cpp` | Driver, calling convention (`ProcCC_Odin` returns up to eight scalars as wasm multi-values, everything else through memory), globals, constants, `__odin_wasm_startup` |
| `wasm_backend_emit.cpp` | Instruction encoding |
| `wasm_backend_opt.cpp` | The optimiser: copy propagation, dead stores, slot promotion, bounds check elimination, inlining, peepholes; runs on every procedure |
| `wasm_backend_expr.cpp` | Expressions, conversions, builtins (`wb_build_builtin_call_internal`), 128-bit integers, endian-specific scalars |
| `wasm_backend_stmt.cpp` | Statements, control flow, `for` over ranges and containers, `switch`, `defer`, the bounds-check-elimination analysis of loops |
| `wasm_backend_rtti.cpp` | Type information, mirroring `Type_Info` in `base/runtime/core.odin` |
| `wasm_backend_map.cpp` | Maps, mirroring `base/runtime/dynamic_map_internal.odin` |
| `wasm_backend_soa.cpp` | `#soa` arrays, mirroring `base/runtime/core_builtin_soa.odin` |
| `wasm_backend_simd.cpp` | `#simd` vectors and the `simd_*` intrinsics, lane by lane |
| `wasm_backend_atomic.cpp` | Atomics (single threaded: plain loads and stores with the right widths) |
| `wasm_backend_link.cpp` | Linking in wasm object files from `foreign import` (the `vendor` libraries ship `*_wasm.o`) |

Outside those files the fork touches upstream in a few small places, all of
which a merge can collide with: `src/main.cpp` (the `-backend:wasm` flag and
running wasm outputs through `wasmtime` for `odin run`/`odin test`, with
`ODIN_WASM_RUNTIME` and `ODIN_WASM_RUNTIME_FLAGS`), `src/build_settings.cpp`
(`Backend_Wasm`, `-wasm-lower-all`), `src/checker.cpp`, and what it took to
build without LLVM and for WASI: `src/gb/gb.h`, `src/microarch.cpp`,
`src/common_memory.cpp`, `src/threading.cpp`, `src/path.cpp`,
`src/string_interner.cpp`, `src/bug_report.cpp`, `src/timings.cpp`,
`src/llvm_backend.cpp` (`ODIN_NO_LLVM`), and one line of `src/parser.cpp`
(`ast_node_size` measures the variant's offset in `Ast` instead of assuming
it equals `sizeof(AstCommonStuff)`, which on wasm32 it does not), `src/linker.cpp`, `src/cached.cpp`
(`mkdtemp`, `fchmod` and `readlinkat` do not exist on WASI). In `core`: `core/testing/runner_single_threaded.odin`
(upstream has its own `core/terminal/terminal_wasi.odin` since December 2026). To see the whole footprint:

    git diff --stat $(git merge-base master upstream/master) master

Build scripts, at the root next to `build_odin.sh`:

- `build_odin_nollvm.sh` -- the compiler without LLVM; it can only generate code with `-backend:wasm`
- `build_odin_wasi.sh [debug|release]` -- the compiler as a WASI module (`odin.wasm`) with [wasi-sdk](https://github.com/WebAssembly/wasi-sdk) (`WASI_SDK=~/wasi-sdk`, `OUT=odin.wasm`); this is what the playground runs in the browser, so its size matters (about 4.7 MB, 1.36 MB gzipped in December 2026; it was 3.7 MB before the November 2026 merge, which brought `checker_global.cpp`, `semantics_writer.cpp`, `big_rat.cpp`, `check_escape.cpp` and `check_atomics.cpp`)

Flags: `-backend:wasm` selects the backend; `-wasm-lower-all` lowers every
procedure of the packages being compiled, not only the reachable ones (it
also ignores `#+lazy`, and skips procedures whose bodies the checker never
checked, such as failed polymorphic specialisations), which is what the sweep
below uses to find unsupported constructs.

## Building and testing

The native compiler is built like upstream (`./build_odin.sh release`, needs
LLVM); it has both backends, and the tests compare them against each other.
The tests need `wasmtime` on the `PATH` (and `wasm-ld` from LLVM for the
reference builds). The test material lives in `tests/wasm_backend/`, its
outputs in `tests/wasm_backend/out/` (ignored by git):

| Command | What it checks | Takes | Expected |
|---|---|---|---|
| `tests/wasm_backend/run.sh` | The differential harness: each `phase*` package built with both backends, run under wasmtime, outputs compared. New backend features get a test here | ~4 min | `188/188 passed` (December 2026; the number grows with the tests) |
| `tests/wasm_backend/upstream_tests.sh [paths]` | Odin's own tests (`tests/internal` by default; `tests/core/*/` and `tests/issues/*/` on request) through both backends, verdicts or output compared. **This is the first thing to run on anything upstream added or changed** | seconds per file | every line `same`, except where the LLVM *reference* itself fails for wasm32 while the backend passes: `test_simd.odin` (an LLVM legalisation error), `test_union_const.odin`, `test_union_const_nonconstantable.odin`, `test_packed_field.odin`, `tests/issues/test_issue_7817`, `test_issue_distinct_constraint` (an assertion in `lb_emit_call`), and `test_128.odin`, where the reference fails `test_128_align` and the backend passes both. In `tests/issues`, the four programs with a `.c` file fail under both for want of the C object |
| `tests/wasm_backend/sweep.sh` | Every core and vendor package lowered whole with `-wasm-lower-all` | ~10 min | `ok=273 fail=1 skipped=115` -- the failure is `vendor/box3d`, whose `box3d_wasm.o` lacks `b3InternalAssert` |
| `tests/wasm_backend/bench/run.sh` | Twelve benchmarks, LLVM `-o:speed` against the backend | ~1 min | see the table below |
| `./build_odin_wasi.sh release` | The compiler still builds without LLVM and for WASI (the merge may have added something `ODIN_NO_LLVM` has to exclude) | ~2 min | `odin.wasm` around 4.7 MB |
| karl2d.com: `playground/_source/test/run_all_examples.sh` | The Karl2D examples compiled and run in a headless Firefox by the playground, on the new `odin.wasm`. **The only test of the WASI build itself**, which can break where the native compiler does not (32-bit pointers, no threads) | ~8 min | `pass=26 fail=0` |

The benchmarks, in milliseconds under wasmtime, as of December 2026 (LLVM 22 /
backend, on another machine than the November numbers): bunnies 27 / 31,
entities 20 / 24, matrix 47 / 47, map 120 / 122, string_map 70 / 88,
sort 58 / 106, sort_struct 39 / 56, fib 9 / 15, fmt 53 / 71, dyn_array 13 / 18,
pixels 26 / 26, particles_soa 55 / 53 (sort and sort_struct were 1256 / 715
and 304 / 181 in November: upstream replaced the sort in `core:slice`). A row
that moves by a fifth or more after a change is a real change. The November
merge moved several rows (map and fmt got much faster, bunnies, sort and
particles_soa slower on the backend side); that was upstream's `core`, not
the backend: the new compiler on the pre-merge `core` (`ODIN_ROOT=` an
export of the previous commit) reproduced the September numbers, and the
generated code of `bench_bunnies` was identical apart from data addresses.
That is the way to tell the two apart after a merge.

## Updating from upstream

The fork's `master` is upstream's `master` plus the backend. Upstream is
merged, not rebased; the merges have been clean because the backend is in its
own files, but everything upstream changes can still *mean* something for the
backend, and that is what the procedure is for.

Remotes: the fork is `https://github.com/karl-zylinski/wodin.git`, upstream is
`https://github.com/odin-lang/Odin.git`. In a fresh clone of the fork add
upstream as `upstream` (`git remote add upstream https://github.com/odin-lang/Odin.git`);
the checkout this was written in has them the other way round, upstream as
`origin` and the fork as `fork`, so read the names below for what they point at.

1. **See what came in.** `git fetch upstream` and then

       git log --oneline master..upstream/master
       git diff --stat master...upstream/master

   Sort the files into: the compiler (`src/`), the runtime (`base/`), the
   library (`core/`, `vendor/`), and upstream's tests (`tests/`). The last
   group is the gift: a new or changed `tests/internal/*.odin` is a ready-made
   check of exactly the thing that changed.

2. **Merge.** `git merge upstream/master`. A conflict can only be in the
   handful of upstream files the fork touches (listed above); resolve keeping
   both sides' intent. Then `./build_odin.sh release`.

3. **Run the harness** (`tests/wasm_backend/run.sh`) and **the upstream tests
   that changed**:

       tests/wasm_backend/upstream_tests.sh $(git diff --name-only ORIG_HEAD master -- tests/internal tests/issues | grep '\.odin$')

   or all of `tests/internal` -- it is quick. `DIFFER` means the backend does
   not do what LLVM does for something upstream cared enough about to test.
   A `DIFFER` where the *reference* is the one that failed to build or run is
   an upstream problem for wasm32 (LLVM has them too); note it, move on.

4. **Read the compiler and runtime changes with the backend in mind.** The
   backend does not link against anything; it *mirrors* things, and every
   mirror can go stale. What to look for, and where it lands:

   | Upstream changed | Look at | Because |
   |---|---|---|
   | `src/checker_builtin_procs.hpp` -- a new `BuiltinProc_*` | `wb_build_builtin_call_internal` in `wasm_backend_expr.cpp`; `wasm_backend_simd.cpp` for `simd_*` | Every builtin the checker accepts needs a case, or the sweep reports "unsupported builtin" |
   | `src/llvm_backend_proc.cpp`, `src/llvm_backend_*.cpp` -- semantics of a builtin or an operation | The same operation in the backend | The LLVM backend is the reference; when its meaning changes (`simd_abs` of unsigned lanes, `simd_select` masks, saturation, poison) the backend must follow. `upstream_tests.sh` on the test that came with the fix tells you |
   | `src/types.cpp` -- a new `Type_*` kind or a change to a type's layout | `wasm_backend_rtti.cpp`, `wb_valtype_of`, `wb_abi_flatten`, conversions in `wasm_backend_expr.cpp` | Size, alignment, how it is passed and returned, how `type_info_of` describes it |
   | `base/runtime/core.odin` -- `Type_Info*`, `Raw_*`, `Source_Code_Location`, `Context`, allocator modes | `wasm_backend_rtti.cpp`, the struct offsets in `wasm_backend.cpp`/`_expr.cpp` | The backend writes these structures into memory by hand, field by field |
   | `base/runtime/dynamic_map_internal.odin` | `wasm_backend_map.cpp` | Map layout, hashing, the procedures called by name (`map_insert_hash_dynamic`, `__dynamic_map_check_grow`, ...) |
   | `base/runtime/core_builtin_soa.odin`, `core_builtin.odin` | `wasm_backend_soa.cpp`, `wasm_backend_expr.cpp` | `#soa` layout, `append`/`reserve` (`__dynamic_array_append`, ...) |
   | Anything renaming a runtime procedure | `grep -o 'wb_emit_runtime_call(p, "[a-z_0-9]*"' src/wasm_backend*.cpp` and `wb_lookup_runtime_procedure` | The backend calls about twenty runtime procedures by name: `bounds_check_error_contextless`/`_with_context` (and the slice and matrix ones, chosen like `lb_emit_bounds_check` does), `default_hasher_fixed` (through `runtime_default_hasher_fixed_name`), `default_hasher_string*`, `cstring_to_string`, `memory_equal`, `__type_info_of`, `extendhfsf2`/`truncsfhf2`/`truncdfhf2` for f16, ... A rename shows up as "runtime procedure not found" at the first program that needs it |
   | `src/parser.hpp` -- `AST_KINDS`, a new node or field | `wasm_backend_stmt.cpp`, `wasm_backend_expr.cpp` | The backend switches on node kinds; a new kind that reaches it is an "unsupported statement/expression" |
   | `src/check_expr.cpp`, `src/check_stmt.cpp` -- new constant folding, new implicit conversions, new `ExactValue` kinds | `wb_const` in `wasm_backend.cpp` | Constants are emitted from `ExactValue`; a new kind or a new place a constant can appear (`#location` in a global initialiser, say) hits `wb_const`/`wb_write_const_data` |
   | `src/entity.cpp`, `src/checker.cpp` -- entity flags, `@(...)` attributes | `wasm_backend.cpp` procedure setup | Calling convention, `#force_inline`, `@(export)`, `@(link_name)`, `foreign` |
   | `core/sys/wasm/js/*`, `base/runtime/os_specific_js.odin`, `os_specific_wasi.odin` | Nothing in the backend, but the playground: `odin.js` is copied from `core/sys/wasm/js/odin.js` at build | The runtime the compiled programs run on in the browser |
   | `src/check_asm.cpp`, `src/asm_tables*.cpp` | Nothing -- the backend has no inline assembly | But they are compiled into `odin.wasm` and are the main reason it grows |

   Changes to `core` in general need no backend work: the sweep compiles all
   of it and says so if it does.

5. **Run the rest**: the sweep, the WASI build, the benchmarks, and the
   playground's examples against the new `odin.wasm` (build the playground with
   `ODIN_WASM=path/to/odin.wasm` to skip the wasi-sdk build; see the
   [playground README](https://github.com/karl-zylinski/karl2d.com/tree/master/playground/_source)).
   Compare against the expected results above. Note the size of `odin.wasm`
   gzipped; the compiler downloads on every playground visit.

6. **Fix what the tests found**, add a test to `tests/wasm_backend/` for it
   (a `phase*` package; `calls.txt` for exported procedures compared one call
   at a time, or a `main` whose output is compared), and run the harness
   again. Then commit the merge and the fixes, `git push` to the fork's
   `master`.

7. **Deploy.** karl2d.com rebuilds the playground from the fork's `master`
   within the hour by itself (its deploy workflow polls both repositories),
   or at once with `gh workflow run Deploy --repo karl-zylinski/karl2d.com`.
   `https://karl2d.com/playground/build.json` says which commits the live
   site was built from.

## What a merge has needed so far

For the record, and as a sense of what to expect:

- 31 commits of inline-assembly work, `type_elem_type` for fixed-capacity
  dynamic arrays, `core:fmt` on named returns: nothing. The asm AST changed
  shape completely and the backend never looks at it.
- `simd_abs` fixed for unsigned lanes upstream: the backend already did it
  right, but the test upstream added (`test_abs.odin`) failed 8 checks under
  the backend for a different reason -- `abs`, `min`, `max` and `clamp` of an
  `f32be`/`f64be` variable ran on the byte-swapped local. Fixed in
  `wasm_backend_expr.cpp`, covered in `phase3_endian`. This is the pattern:
  the upstream test is worth more than the upstream diff.
- 40 commits, mostly `vendor` and a NEON port: two things, both found by
  running the upstream tests that changed. The checker started folding a
  compound literal of a bit_field type into a constant (`test_bit_field.odin`
  line 138), which reached `wb_const`/`wb_write_const_data` as an
  `ExactValue_Compound` of a type they had no case for; and the fix for
  `#location` in a global initializer (`tests/issues/test_issue_7564.odin`)
  turned out to be unsupported in the backend in *any* position, since the
  harness only ever used it through `#caller_location` defaults. Both in
  `wasm_backend.cpp`/`_expr.cpp`, covered by `phase2_structs_bitfield` and
  `phase4_location`. Also from that merge: `odin test` of a `main`-style
  program says "0 tests" under both backends, which is why `upstream_tests.sh`
  uses `odin run` for files without `@(test)`. And the LLVM reference itself
  aborted on the new `test_simd.odin` for wasm32 ("Do not know how to split
  the result of this operator"), an upstream LLVM problem; the backend passed
  all 14.
- The same merge, once `upstream_tests.sh` existed and *all* of `tests/internal`
  was run for the first time: four gaps that predate every merge and that the
  harness had never asked about. `%%` was `((a % b) + b) % b`, whose sum
  overflows (`1 %% max(i32)` gave -1; `test_modmod.odin`, 8 of 13 tests);
  a global or `@(static)` `any` given a constant got the constant's bytes
  instead of a pointer and a typeid, because the serialisability check's
  "16 bytes is an i128" clause also fits `any` (`test_global_any.odin`);
  `#branch_location` was not implemented (`test_branch_location.odin`); and a
  constant whose variant is a variant of a variant (`Outer(Inner(x))`,
  `Maybe(UI)` given an int) panicked in `union_variant_index_checked`
  (`test_union_const.odin`). Covered by `phase4_modmod`, `phase4_any_globals`,
  `phase4_location` and `phase4_union_const`. The lesson is the same one:
  upstream's tests find what the harness does not think to ask.
- 1190 commits, September to November 2026 (the checker split into
  `checker_global.cpp`, exact rationals for untyped float constants,
  `@(align=N)` on variables, array-backed bit_sets, the address intrinsics,
  C vararg tests, a rewrite of the map runtime, `vendor/darwin`): the first
  merge with conflicts, four of them, all trivial (`-wasm-lower-all` next to
  the new `-no-*-analysis` flags, the dependency-set worker in `checker.cpp`,
  and the microarch procedures the fork had moved out of `llvm_backend.cpp`,
  whose upstream i386 change went into `microarch.cpp`). The build then broke
  three times: `tav.value` became an accessor, `ExactValue_Rational` and
  complex/quaternion parts that are `ExactValue`s themselves (`wb_const`,
  `wb_write_const_data` convert them with `exact_value_to_float`), and
  `CLOCK_THREAD_CPUTIME_ID` in `timings.cpp` for WASI. Every program then
  crashed: the bounds check procedures had become `*_contextless` /
  `*_with_context` pairs. The harness caught `default_hasher_fixed` (the hash
  of an int key differed). After that, two reviews of the upstream diff and
  the upstream tests found twenty-odd things, each now a `phase4_*` package:
  `min(T) / -1` wrapping, shift amounts wider than the shifted type (and in
  `simd_shl`/`simd_shr` and 128-bit shifts), booleans compared by truth,
  multi-value calls in compound literals, array conversion by depth and
  constants broadcast into nested arrays and union variants, omitted fields
  converted to a union, `@(align)` variables and frames aligned above 16,
  padding of flattened parameters and `---` structs left unzeroed (why
  `test_rvo_declaration` printed equal values that compared unequal), the
  operators on `#simd` values, `[N]matrix op matrix`, the equality procedure
  of `#simd` map keys calling itself, swizzles of swizzles, array-backed
  bit_sets and `~x` as `mask &~ x`, `c_va_start`/`c_va_arg`/`c_va_end`
  (the wasm32 convention: promoted arguments in a stack buffer, one trailing
  pointer), `for x in m[key]`, compare-exchange of floats by bits, `using` an
  `#soa` pointer, `variadic_index` of a deferred polymorphic procedure,
  NaN payloads of float constants, f64 to f16 in one rounding, and
  `frame_address`/`stack_pointer`. Fixing `upstream_tests.sh` to see a bare
  `@test` exposed four older gaps (`overflow_*` on 128-bit integers, i128
  matrices, imported procedure groups, constant slices with field values),
  and the sweep two more: `-wasm-lower-all` picked up polymorphic
  specialisations whose bodies were never checked (`check_min_dep_bodies_were_checked`
  is new upstream), and the new `core:compress/deflate` slices and indexes
  through `^[^]u8`. `odin.wasm` grew by a fifth. And the playground found
  the one thing nothing native could: with `TypeAndValue` in the AST header
  replaced by the smaller `AstTypeAndValue`, `sizeof(AstCommonStuff)` is 20
  on wasm32 while the 8-aligned variant union starts at 24, so every AST
  node was allocated 4 bytes short and the next node overwrote its tail
  (a field list whose `count` was a pointer). Invisible on 64-bit, where
  both are 32. Hence the `ast_node_size` line above, and why the playground
  run is on the list.
- 995 commits, December 2026 (`Type_Info` variants as subtypes behind a union
  of pointers, the `#soa` rework, range snapshots, a new sort, path
  confinement, `core:archive`, `core:crypto/tls`): two conflicts, both in
  files the fork touches (`run_subprocess` gained a `term_signal` parameter in
  `main.cpp`; `get_tune_microarchitecture` and the `-microarch:native` change
  went into `microarch.cpp`, with a forward declaration in `llvm_backend.cpp`).
  One silent one: upstream added `core/terminal/terminal_wasi.odin` next to the
  fork's `terminal_other.odin` (`js, wasi`), so every wasi program that imports
  `core:terminal` stopped compiling under *both* backends, and
  `upstream_tests.sh` said "0 differ" for all of `tests/internal` because both
  failed the same way. When everything is `same`, look at one log. The fork's
  file is gone; `terminal_js.odin` is upstream's again. Then: every program
  with RTTI panicked the compiler (each `type_table` entry is now a whole
  `Type_Info_X` record with the `Type_Info` header first and `variant`
  pointing at the entry itself, `usings` became `field_flags`), and the
  deprecated `case Type_Info_X:` / `.(Type_Info_X)` forms need
  `type_info_variant_shim_type` in union casts, `&x.(T)` and type switches.
  `#soa`: `intrinsics.type_soa_field_sizes` (every `append` to an
  `#soa[dynamic]` needs it), `#soa[dynamic; N]T`, `s.x` as a slice,
  `#soa_split` fields and their views, `soa_unzip` per field,
  `#soa[N]T` <-> `[N]T`, `#soa[]T{...}` literals, staggered inline columns,
  ranging over an `#soa` pointer (`phase5_soa`). The rest is in
  `phase5_merge`: `simd_lanes_shift_left/right`, `simd_odd_even` now
  interleaving, `fixed_point_mul/div(_sat)` at twice the width (`core:math/fixed`
  uses them now; 128-bit operands would need 256-bit arithmetic and are still
  unsupported, so `tests/core/math/fixed` does not build), `prefetch_*` as
  no-ops, `min`/`max` of 128-bit integers (`core:net`), `read_cycle_counter`
  through `runtime._read_cycle_counter` on wasi and js, `#load_directory`,
  `#caller_expression` with the exact text, `-path-prefix-map` and
  `-source-code-locations` in `#location` and RTTI, a constant cut down to a
  `using` subtype (`g: Tile = Tile_Ground{...}`), swizzles with more than four
  indices as assignment targets, a multiple assignment reading every value
  before a later call can change it (and copying what goes into an `any`),
  by-value `deferred_in` arguments snapshotted at the call. And one that
  predates every merge and that `tests/issues/test_range_snapshot` found:
  `for x in array` copied a fixed or dynamic array first, where the LLVM
  backend ranges over it in place and reads a dynamic array's data and length
  again for every element, so that an `append` or a `clear` in the body is
  seen. Likewise older: a constant slice literal in a procedure
  (`list := []int{0, 1, 3}`) pointed at one static backing array, so what a
  loop body wrote into it was still there on the next iteration
  (`tests/core/container`, `test_bit_array_bias`); its backing is now copied
  into the frame, as LLVM does. A semantic-compression review after the merge
  found two more bugs that were copies drifting apart: the optimiser's
  dropped-block-result rewrite had its own copy of `wb_opt_block_exits` without
  the `br_table` check, and the type assertion check built its own
  file/line/column and ignored `-source-code-locations`.
  The sweep's new failures were all one of three things: the builtins
  above, a compiler panic on `max` of `u128`, and new packages that import
  `core:os` (now in `sweep_skipped.txt`). For the WASI build: `mkdtemp`,
  `fchmod` and `readlinkat` are guarded, and file identity falls back to the
  path when the host reports inode 0 for everything (the playground's
  `wasi.js` does), because upstream now tells packages apart by file id.
  Known gaps after this merge, each with an upstream test that shows it:
  `"c"` procedures taking `#simd` vectors (`tests/issues/test_issue_wasm_c_vectors`,
  needs clang), and two `tests/core` packages that overflow the 1 MB shadow
  stack under the backend where the LLVM build does not, because frames do not
  share slots between temporaries (`tests/core/slice` sorting 20000-byte
  elements, `tests/core/encoding/json` at the nesting limit).
  This merge was done on Windows through WSL: a checkout with CRLF line
  endings breaks `calls.txt` (every call "produced no output"), so the tests
  need a checkout with LF.