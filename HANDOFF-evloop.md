# Handoff: evloop, async objectstore and iceberg

Where the evloop work stands on 2026-12-20, for picking it up on sai. Every
commit below is pushed; nothing exists only in the old cloud container.

## The plan, and where each part is

1. **Phase 1 (done):** extract flare's async machinery into a library.
   This is [magmalake/evloop.mojo](https://github.com/magmalake/evloop.mojo)
   (public), credited to flare and Ehsan M. Kermani in its README, NOTICE and
   every file taken from flare.
2. **Phase 2 (done):** `AGENTS.md` in evloop: how to write futures on it.
3. **Phase 3 (partly done):** port objectstore, iceberg and their
   dependencies to evloop.
   - Done: objectstore gets async reads and an evloop transport; iceberg's
     scan opens files as per-file pipelines. Both are in open PRs.
   - Not done: a non-blocking PostgreSQL catalog, and census on the new
     revisions. Real S3 has never been tested.

Census itself is unchanged by this work. The census upgrade to Mojo 1.3.0
lives on census's `mojo-1.3.0` branch (not merged at the time of writing);
everything here was built against the library revisions that branch pins.

## Repositories and revisions

| Repo | Branch | Head | State |
|---|---|---|---|
| magmalake/evloop.mojo | `main` | `e47a1bc` | Pushed, public. Conda package `evloop-mojo` 0.1.0 |
| magmalake/objectstore.mojo | `evloop-backend` | `070ba6f` | [PR #51](https://github.com/magmalake/objectstore.mojo/pull/51), open |
| magmalake/iceberg.mojo | `evloop-scan` | `86a44f4` | [PR #153](https://github.com/magmalake/iceberg.mojo/pull/153), open, depends on #51 |

Merge order: **#51 first.** #153 pins objectstore to `0f6b8ae` (a commit on
#51's branch), in all three dependency tables of iceberg's `pixi.toml`.
After #51 merges, move that pin to the merge commit. iceberg's CI checks
out objectstore's `main`, so #153's CI fails until #51 is merged.

## What exists

### evloop (`/src/evloop`)

- **Futures:** a `Future` trait (`poll(mut cx) -> Poll`, then `take()`), and a
  `Poll` that can wait on an fd and a deadline at once.
- **Executor:** `Executor`, `spawn` and `JoinHandle` (dropping a handle aborts
  its task), `block_on`, `join_all`, and `JoinAll[F](fs, limit=N)` with an
  in-flight limit. It raises on deadlock instead of hanging.
- **Combinators:** `Sleep`, `Timeout[F]`, and `Try[F]` (a failure becomes
  `None`). `Offload[J: Job]` runs a blocking call on a thread.
- **Networking:** `net` has TCP connect, accept, write and read futures, and
  DNS via `Resolve` (on a thread). `ConnectHost` tries each address in
  happy-eyeballs order.
- **TLS:** `tls` uses OpenSSL 3 loaded with `dlopen`, so there's no C shim.
  Certificates and host names are verified by default.
- **HTTP:** `http` is an HTTP/1.1 client: `HttpCall` futures and a keep-alive
  `HttpPool`, with one retry of an idempotent request on a dead pooled
  connection.
- **No C shim:** the wakeup channel is a socketpair used with `send`/`recv`,
  and `fcntl` is declared variadic. Every C symbol is declared exactly as
  flare_mlake, dista and morca declare it; `tests/test_libc_abi.mojo` checks
  they link together.
- **Tests:** 95 tests in 9 files under `tests/`, each passing when last run,
  on Linux x86-64. Not run on macOS.

### objectstore (PR #51)

- **Dependency:** `evloop-mojo` (pinned `e47a1bc`) in the workspace and the
  package.
- **`objectstore.aio`:**
  - `ReadRangesMany` is `read_ranges_many` as a future.
  - `RequestMany` is `request_many` as a future; each request retries on its
    own.
  - A process-wide free list of evloop `HttpPool`s, which `http_evloop`
    shares.
- **`objectstore.http_evloop`:** an opt-in transport, `http_evloop.install()`.
  libcurl stays the default.
- **Tests:** `pixi run test-evloop` passes 92 of 92 on libcurl and 92 of 92
  on evloop (MinIO, the IMDS mock and the local HTTP server). CI now runs it.

### iceberg (PR #153)

- **The change:** `_OpenFile` is one future per data file: footer, then
  `open_data_file`, then chunks. A group is one `JoinAll`
  (`_open_group_pipelined` in `scan.mojo`).
- **Option:** `ScanOptions.pipelined_open` defaults to on; `False` gives the
  old two rounds.
- **API:** `FileIO.read_ranges_many_async`.
- **Build:** `ICEBERG_INCLUDES` gains `-I ../evloop.mojo/src`, and CI checks
  out evloop.
- **Tests:** 364/364, 12/12, 17/17 (main: 362, 12, 17). Two new tests compare
  the pipelined open with the two rounds, locally and on MinIO.

## Setting up on sai

1. Lay the repos out as siblings, since iceberg builds from sibling sources:

   ```sh
   mkdir -p ~/mlake && cd ~/mlake
   git clone https://github.com/magmalake/evloop.mojo
   git clone -b evloop-backend https://github.com/magmalake/objectstore.mojo
   git clone -b evloop-scan https://github.com/magmalake/iceberg.mojo
   ```

2. Clone iceberg's other siblings at the revisions census's `mojo-1.3.0`
   branch pins:

   | Dir | Repo | Rev |
   |---|---|---|
   | threads.mojo | magmalake/threads.mojo | `2a243ca26617f414be86ce725c24f1f5d316ffe9` |
   | hashes.mojo | magmalake/hashes.mojo | `2dadac1f6c00136e5ef3686b1694f129df8acbe1` |
   | deflate.mojo | magmalake/deflate.mojo | `3a8e01afee5de41d999a378842df229b574200dc` |
   | avro.mojo | magmalake/avro.mojo | `dcc171bdb5e9b5b4238563979064e133abf0d12d` |
   | thrift.mojo | magmalake/thrift.mojo | `345a53de0c12080b974674622d42651a24dde217` |
   | snappy.mojo | magmalake/snappy.mojo | `92db72fe849fe20dfb8f7e2aab937e135568a7bd` |
   | parquet.mojo | magmalake/parquet.mojo | `c7edf6181e81a8edb9afa17a0d65fa19de7eac9a` |
   | arrow-mlake.mojo | magmalake/arrow-mlake.mojo | `89322366d9a3ff5fb08180dc834a67316e863b6b` |
   | memory-region.mojo | magmalake/memory-region.mojo | `09a07f63bba691ab5ab747dd8b846b437ce33809` |
   | roaring.mojo | magmalake/roaring.mojo | `d92942f84c5d20ac599e78720400ae7b3b52e195` |
   | zstd.mojo | magmalake/zstd.mojo | `fc95864a0e5c42ba13f5b45d839953215a734d21` |
   | lz4.mojo | magmalake/lz4.mojo | `e27df2bab7f71ec32d031dcddfeab588c86662e2` |
   | brotli.mojo | magmalake/brotli.mojo | `d9894579cd773a3e275aa1625826161fae500c5a` |
   | sqlite.mojo | magmalake/sqlite.mojo | `4c4fbafea95a57e26a2f999b49b0082bee7a544f` |
   | postgres.mojo | magmalake/postgres.mojo | `6a59f691ff12af3008b84588cf3ef3be671922de` |

   For example:
   `git -C threads.mojo init -q && git -C threads.mojo fetch -q --depth 1 https://github.com/magmalake/threads.mojo 2a243ca2… && git -C threads.mojo checkout -q FETCH_HEAD`

3. Install and run the suites: `pixi install`, then `pixi run test` in each
   repo, and `pixi run test-evloop` in objectstore. Expect the numbers above.
   - The cloud sandbox couldn't reach `shards.prefix.dev`, so each workspace
     there had a local `.pixi/config.toml` with
     `[repodata-config] disable-sharded = true`. That file is ignored by git
     and shouldn't be needed on sai.
   - On sai, PostgreSQL should start (in the sandbox, `initdb` refused to run
     as root), so iceberg's SQL-catalog tests should run on Postgres too.

## Next steps

1. **Real S3 (needs sai).** Run objectstore's suite on the evloop transport
   against a real bucket over real TLS. Then time an iceberg scan of an S3
   table with `pipelined_open` on and off, and libcurl against `http_evloop`.
   Real S3 has never been tested.
2. **Proxy support, if sai's network goes through one.** evloop has no
   `HTTPS_PROXY` (CONNECT) support yet.
3. **Merge #51, then move #153's objectstore pin** to the merge commit.
4. **Non-blocking PostgreSQL catalog:** a `PgQuery` future over libpq's
   non-blocking API (`PQsendQueryParams`, `PQsocket`, `PQconsumeInput`,
   `PQisBusy`), with connecting in `Offload`. The SQL catalog is iceberg's
   `catalog/sql.mojo` with `_sqldriver.mojo`; postgres.mojo loads libpq with
   `dlopen`.
5. **Census:** pin `evloop-mojo` and the merged objectstore and iceberg
   revisions on the `mojo-1.3.0` line, then compare a pipeline run. CLAUDE.md
   asks that a pipeline's first docstring paragraph change only if what it
   records or when it runs changes; this work changes neither.
6. **Later:**
   - make `read_ranges_many` itself `block_on(ReadRangesMany)` once evloop is
     trusted on real S3;
   - run evloop's tests on macOS (kqueue);
   - move flare_mlake onto evloop.

## Things learned the hard way (also in evloop's AGENTS.md)

- **Mojo destroys a value at its last use.** Keep listeners and executors
  alive with `_ = x^` after the point where they must still exist.
- **`String.find` returns `Optional[Int]`** in Mojo 1.3.
- **evloop wakers only work on the thread that made the executor.** Pools
  move between threads through the free list; executors don't.
- **Never declare `read`, `write` or `pipe` with `external_call`:** they
  collide with the stdlib's and morca's declarations.
