# Drafts vs. nightly changelogs, 2026-W46 to 2026-W49

> **Revised drafts.** The comparison below is of the first drafts, in commit
> `d80ff79`. The drafts in this directory were then regenerated with the
> prompt and diff changes in "Suggested changes": breaking changes first,
> renames grouped into one bullet, "and more"/"among others" marking partial
> lists, a shared fixes bullet, and changed changelog entries sent as
> `first_line`/`gained`/`lost` runs of words. See "After the revision" at
> the end.

Each draft's Mojo and MAX bullets were compared with the lines that
`Mojo/docs/site/nightly-changelog.md` and `max/docs/site/nightly-changelog.md`
gained over the same week in modular/modular. The weeks use the commit ranges
`modular_week` logged:

| Week | Range on main | Mojo changelog lines added | MAX changelog lines added |
|---|---|---|---|
| W46 | `2841b31..e6e596c` | 120 | 43 |
| W47 | `e6e596c..4224c14` | 222 | 115 |
| W48 | `4224c14..c271fd9` | 103 | 39 |
| W49 | `c271fd9..ef5ce7a` | 204 | 31 |

Every commit a draft cites was checked: each exists in its week's range, and
its subject matches the bullet that cites it. No draft says something that
neither the changelog nor a cited commit supports. The exceptions below are
about stale news, scope and emphasis.

## 2026-W46

**Covered by both.** The `__guard case` statement (including `comptime __guard`).
The `match` warning when literal cases have no catch-all. Unbound parameters
whose default depends on another parameter. Mixing arguments with unpacked
packs. Conditional types refined inside `comptime if`. `stdin`/`stdout`/`stderr`
as `BorrowedFileDescriptor`. `c_pid_t` as `c_int`. `SIMD.try_cast()`. Shortest
round-trip float printing. `**` keeping the full exponent. `Process.run()`
arguments. `input()` after the first piped line. MAX: `eager=True`, the flat
`PipelineArgs` flags, `Device.architecture_version`, and Qwen 3.5 speculative
decoding reading images.

**Missed changelog entries.**
- A `SIMD` built from a list literal with the wrong number of elements is now
  a compile-time error. Before, `var x: Int = [1, 2, 3, 4]` compiled and kept
  only the first element. This one breaks code that compiled before.
- On Apple GPUs, building a `SIMD` from device-buffer elements no longer
  reads zeros.
- Writes through a `mut` variadic pack could be lost. That is fixed.
- `atol("9_ ")` is now rejected.
- MAX: the antialiased bicubic resize now matches Pillow bit for bit on uint8.
  This was a change to an existing entry.

**Claims the changelog doesn't support this week.**
- *Error:* the MAX bullet "The legacy `Layout` and `IntTuple` types are
  removed from the `layout` package" is old news. That entry was already in the
  MAX changelog before the week (line 349 at `2841b31`). The week's only change
  was the cited commit `c51f3b0` ("[Docs] Retire the legacy layouts page"). It
  is a documentation commit that renamed `layout.tile_layout` to
  `layout.layout` inside that existing entry. The model wrote about an entry
  marked `"change": "changed"` as though it were new, even though the prompt
  says such an entry is news only if its new lines are.
- *Imprecise:* the `PipelineArgs` bullet presents
  `--pipeline.runtime.max-batch-size` → `--pipeline.max-batch-size` as a
  general rename. The changelog gives it as the benchmark engine's spelling;
  the change makes `PipelineArgs` match `max serve`'s existing flags.

## 2026-W47

**Covered by both.** `find()`/`rfind()` returning `Optional[Int]`, including
the two patterns that still compile but now give wrong answers. Multi-clause
`if`/`comptime if`/`__guard`. `IOError` from `std.os`, `open()`, `FileHandle`
and `Path`. `try` unifying raised error types. `snake_case` members for
`Ordering` and `FastMathFlag`. Interior origins. The warning for a closure
that captures an `UnsafeAnyOrigin` value. MAX: `compile_closure()` and
`enqueue_closure()`, `stencil()` taking a `Coord`, `parallelize_over_rows()`,
`trace_arg()` and `trace_slice_arg()`, `ManagedTensorSlice` rejected on
`execute`, ten-token streaming chunks, and LFM2-VL.

**Missed changelog entries.**
- The new "Library stabilizations" section: `Span` (with `ImmSpan` and
  `MutSpan`), `Hashable` and `Hasher` are declared stable.
- `mojo precompile --namespace`, which allows importing a `.mojoc` package
  from a namespace.
- Mojo no longer deletes compilation caches that another installed Mojo or MAX
  still uses (#7339), so projects on different versions can share one cache.
- `std.sys.exit()` is now `-> Never`. Also new: `VariadicPack` is `Writable`,
  `Path.devnull()` exists, and `List(length=, fill_with=)` accepts a function
  that raises.
- Fixes: `FileHandle` reads and writes over 2 GiB on macOS, `unsafe_memmove`
  and `List.insert()` at compile time (#7669), NUL bytes in t-strings, and
  `find("", start)`.
- MAX: `bfloat16` models now run on CPU (#7611), which removes a startup error
  users hit.
- MAX: `GGUFWeights` uses MAX's own parser, so the `gguf` Python package is
  no longer needed, and the C API gains GGUF loading and writing.
- MAX: precompiled MEF reuse now verifies the graph body. Before, an edited
  graph could silently run the old program, and a mismatch now raises
  `ArtifactBodyMismatch`.
- MAX: `allreduce_post_norm_residual_rms_norm`.

**Claims the changelog doesn't support.** None. The `__guard` part of bullet 2
repeats W46. The changelog rewrote that entry this week to add Boolean
conditions, and the bullet's focus on multi-clause conditions is new.

## 2026-W48

**Covered by both.** `guard` made stable. Experimental multiple typed `except`
clauses. Removal of APIs deprecated in Mojo 1.2; the replacements quoted are
correct. `SIMD.shuffle()` masks. Rejection of `f(items, items[0])`. Interior
references invalidated through origin parameters. `snake_case` members for
`Level` and `TestResult`. `Iterator.count()`. macOS crash reports. MAX: the
CPU Gaussian stream, `Coord` for elementwise positions and shape functions,
the dynamic shared memory launch, and `KVConnector.offload(placement_key=)`.

**Missed changelog entries.**
- The `ref` argument convention with a parametrically mutable origin now
  promises read-only access, so such calls no longer invalidate references
  derived from the argument. This changes what the borrow checker accepts.
- Compile-time verification of `@__nested_origins_read_only` (experimental).
- A `@deprecated` method that satisfies a trait no longer warns at the
  conformance list.
- MAX: GPU kernels doing random reads or atomics on large host buffers run up
  to 150x faster on DGX Spark.
- MAX: how `max benchmark` starts rate-paced multi-turn runs. Leaving it out
  is reasonable for this audience.

**Claims the changelog doesn't support.** None. The bullet that removes the
Mojo 1.2 deprecations lists only two of the four groups, which is fine for a
summary.

## 2026-W49

**Covered by both.** The `Optional` cases `some`/`none`. Typed `except`
clauses made stable, including the change from `__as` to `as`. `snake_case`
member renames (`AddressSpace`). `snake_case` value parameters
(`TypeList.reduce`). Renamed triviality flags. `Dict.keep_if()`.
`Dict.get_or_insert()`. `assert_raises[T]()`/`error=`. `Iterator.fold()` and
`reduce()`. MAX: models moved to `max[contrib]`, eager `Tensor` out of
`max.experimental`, `einsum()`, `ops.cond()` type inference, and
`max quantize`/`max quantize-report`.

**Missed changelog entries.**
- *Breaking, and the counterpart of a renaming the draft does cover:* stdlib
  type parameters are now `PascalCase`. Callers passing them by keyword must
  change, for example `rebind[DestType=Int](x)` in place of
  `rebind[dest_type=Int](x)`. The draft mentions value parameters going
  `snake_case` but not this.
- `Dict` and `Set` take a `HasherBuilder` parameter in place of a `Hasher`.
  This breaks code that passes a custom hasher, and it prepares seeded hashing.
- References to `match`/`if case` payloads, `Optional`'s included, are now
  invalidated when the subject is reassigned. This breaks code that compiled
  before.
- `String(from_utf8=)` raises `UTF8Error` with `valid_up_to()`.
  `ImmutAnyOrigin` is deprecated in favor of `ImmAnyOrigin`. Module aliases
  are now `PascalCase` (`default_hasher` → `DefaultHasher`).
- Element-specific origins for tuple and pack indexing.
- Fixes: float `divmod(x, 0.0)`, `sinh()`/`cosh()` for large inputs, and
  `float64` `exp()` accuracy.

**Claims the changelog doesn't support, or overstates.**
- *Misleading:* "Qwen3 and Gemma 3 text generation moved into `max[contrib]`.
  Install it … before running `max serve` on a Qwen3 model." The Qwen3 part
  is right. For Gemma 3, the changelog says text still serves from the built-in
  `Gemma3ForCausalLM_ModuleV3` unless ModuleV3 isn't preferred or can't serve
  the encoding, so most Gemma 3 users need nothing new.
- *Citation only:* the `einsum()` bullet cites `8037b24` (einsum) for the
  `ops.cond()` sentence too. The changelog supports that sentence, but the
  commit doesn't.

## Overall

The drafts are accurate. Every bullet rests on a changelog entry, the cited
commits match, and the spellings, examples and replacements that were checked
are right. There is one factual error: W46 presents the removal of the
`Layout`/`IntTuple` types, which was already in the changelog, as that week's
news. There is one misleading line: W49's Gemma 3. The main weakness is
coverage. Each week the drafts hit the 6 + 4 bullet cap and leave out several
breaking changes, such as W46's SIMD list literals, W49's `PascalCase` type
parameters, `HasherBuilder` and invalidated payload references, plus W47's
stabilization list and `bfloat16` on CPU. Apart from W46's combined bullet,
they also leave out bug fixes. The drafts surfaced nothing from commits that
the changelog lacked, so for these weeks the commit facts were used for
citations, not as extra material.

Token use was higher than the README's estimate of 10,000 to 18,000 tokens in:
19,275 to 35,540 tokens in per week.

## Suggested changes

1. **Changed entries.** For an entry marked `"change": "changed"`, send only
   the lines it gained, not its first line. Alternatively, add a field such as
   `"already_published": true` with the old first line. That would have
   prevented the W46 `Layout` error.
2. **Breaking changes first.** Ask the model to flag every entry that makes
   code that compiled before fail to compile or change behavior, and to put
   those first. Also allow a final "Also breaking:" bullet that only names
   them, so the cap doesn't push them out.
3. **Cap or grouping.** Either raise `MOJO_BULLETS` from 6 to about 8, or
   group the rename-style entries (`snake_case` members, `PascalCase`
   parameters, triviality flags) into one "Renames this week" bullet. That
   leaves room for substantive changes.
4. **Fixes.** Add a single optional "Fixed" bullet per product for
   correctness fixes a user may have hit, as W46 did.
5. **Stabilizations.** Treat a "Library stabilizations" list as a single
   item worth a bullet.
6. **Scope qualifiers.** Remind the model to keep a scope the entry states,
   such as "the benchmark engine's" flags or "Gemma 3 still serves from the
   built-in architecture", rather than generalizing it.
7. **Token estimate.** Update the token range in the README: busy weeks
   such as W47 send over 35,000 tokens.

## After the revision

Same weeks, same facts. Each week used one request: W46 25,135 tokens in,
W47 36,409, W48 19,953 and W49 26,039, $0.28 in all.

**Now covered** (missed before): W46's SIMD list-literal compile error, and
fixes grouped into one bullet. W47's stabilization list (`Span`, `Hashable`,
`Hasher`), `mojo precompile --namespace`, `bfloat16` on CPU, MEF
verification and the in-house GGUF parser. W48's read-only `ref`
convention and DGX Spark speedup. W49's `PascalCase` type parameters,
`HasherBuilder`, `UTF8Error` and the deprecated-alias renames, grouped.

**Fixed:** W49 now says that Gemma 3 text still serves from the built-in
`Gemma3ForCausalLM_ModuleV3` in some cases. The W46 `PipelineArgs` bullet
now names the benchmark and cascade CLIs.

**Corrected by hand** after the revision (the drafts' header lines say so):
- W46: removed the MAX Layout bullet. The source tree already had
  `layout/layout.mojo` before the week, and there was no
  `layout/tile_layout.mojo` at either end of it, so the week's edit to that
  entry only corrected a module name in the changelog text. Nothing changed
  for users.
- W47: replaced the unclear sentence about `Ordering`. Both `Ordering` and
  `FastMathFlag` get `snake_case` members with deprecated aliases, and only
  `FastMathFlag`'s match patterns, `String()` and `repr()` change.
- W48: the `Level`/`TestResult` bullet now says that the uppercase names
  remain as deprecated aliases, so existing code keeps compiling.

**Still to watch:**
- The two weeks' snake_case bullets (W47, W48) overlap with W49's grouped
  rename bullet. That is right for weekly issues, but an editor combining
  weeks should merge them.
