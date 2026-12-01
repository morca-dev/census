"""What a repository's own CI said about a commit, for `mojo.migration_ci`.

A repository that moves to another Mojo version and runs its CI on that
commit has tested the version for the census. `parse_runs` reads GitHub's
workflow runs of a commit (`GET /repos/{owner}/{repo}/actions/runs?head_sha=…`)
into one `CiRow`; `ci_of` asks, waiting out rate limits as mojo_stats does;
`select_due` picks the migrations to ask about; `ci_by_version` counts the
answers per Mojo version, for the Migrations page.

Only the repository's own workflows count: a run GitHub starts by itself
(code scanning's default setup, Pages, Dependabot) has a `path` under
`dynamic/` and is left out. What a workflow does is not looked at, so a
`passed` says the repository's workflows passed on that commit, not that
they built Mojo.
"""

from std.time import sleep

from morca.civil import now
from morca.tables import BatchBuilder
from parquet import RecordBatch

from cols import col, i64_at, str_at
from detect import long_of
from fetch import github
from jscan import Range, each, field, text
from lake import migration_ci_schema, try_load
from model import Migration
from overview import DAY_US
from stats import limited, state_of, wait_seconds
from versions import compare_versions


comptime MAX_AGE_DAYS = 270
"""How old a commit can be and still be asked about. GitHub no longer lists
the runs of a commit after some months (bgreni/EmberJson's stop about ten
months back), and a commit with none reads the same as one whose runs are
gone."""
comptime SETTLE_DAYS = 3
"""A commit younger than this is asked about again on each run: its CI may
not have started when it was first asked, and a failed run may be run
again."""


@fieldwise_init
struct CiRow(Copyable, Movable):
    var repo: String
    var sha: String
    var committed_at: Int64
    """Microseconds since the epoch, as are `checked_at`."""
    var state: String
    """`passed`: a workflow succeeded and none failed. `failed`: one failed.
    `running`: none failed and one hasn't finished. `none`: no run of the
    repository's own workflows, or only skipped and cancelled ones. `gone`
    or `blocked`: GitHub no longer answers for the repository."""
    var runs: Int64
    var passed: Int64
    var failed: Int64
    var checked_at: Int64

    def settled(self, now_us: Int64) -> Bool:
        """Whether the row is final: not `running`, and its commit old enough
        that its runs won't change."""
        return self.state != "running" and now_us - self.committed_at >= Int64(SETTLE_DAYS) * DAY_US


def _key(repo: String, sha: String) -> String:
    return String(repo, " ", sha)


def parse_runs(repo: String, sha: String, committed_at: Int64, body: String, checked_at: Int64) -> CiRow:
    """The row of a commit from GitHub's list of its workflow runs (the first
    100, which is more than a commit has)."""
    var b = body.as_bytes()
    var runs = Int64(0)
    var passed = Int64(0)
    var failed = Int64(0)
    var running = Int64(0)
    for it in each(b, field(b, Range(0, len(b)), "workflow_runs")):
        if text(b, field(b, it, "path")).startswith("dynamic/"):
            continue
        runs += 1
        if text(b, field(b, it, "status")) != "completed":
            running += 1
            continue
        var conclusion = text(b, field(b, it, "conclusion"))
        if conclusion == "success":
            passed += 1
        elif conclusion == "failure" or conclusion == "timed_out" or conclusion == "startup_failure":
            failed += 1
    var state = String("none")
    if failed > 0:
        state = String("failed")
    elif running > 0:
        state = String("running")
    elif passed > 0:
        state = String("passed")
    return CiRow(repo, sha, committed_at, state^, runs, passed, failed, checked_at)


@fieldwise_init
struct Asked(Movable):
    """What `ci_of` found: the row, or none for a reply that is neither an
    answer nor a missing repository (`error`, which says what it was); the
    requests made, the seconds waited and the rate limit left."""

    var row: Optional[CiRow]
    var error: String
    var calls: Int
    var waited_s: Int
    var remaining: Int


def ci_of(m: Migration, max_wait_s: Int) raises -> Asked:
    """Asks GitHub for the workflow runs on migration `m`'s commit, waiting
    out rate limits for at most `max_wait_s` seconds in all; raises when
    that isn't enough."""
    var calls = 0
    var waited = 0
    var attempt = 0
    while True:
        var r = github(String("/repos/", m.repo, "/actions/runs?head_sha=", m.sha, "&per_page=100"))
        calls += 1
        if limited(r):
            var w = wait_seconds(r, Int(now()), attempt)
            if waited + w > max_wait_s:
                raise Error(
                    m.repo, ": GitHub's rate limit (HTTP ", r.status,
                    ") would take ", w, " s more after ", waited, " s",
                )
            sleep(Float64(w))
            waited += w
            attempt += 1
            continue
        if r.status >= 500 and attempt < 3:
            sleep(Float64(5 * (attempt + 1)))
            waited += 5 * (attempt + 1)
            attempt += 1
            continue
        var at = now() * 1_000_000
        if r.status == 200:
            return Asked(parse_runs(m.repo, m.sha, m.at, r.body, at), String(), calls, waited, r.remaining)
        var state = state_of(r.status)
        if state == "gone" or state == "blocked":
            return Asked(
                CiRow(m.repo, m.sha, m.at, state^, 0, 0, 0, at), String(), calls, waited, r.remaining
            )
        # Anything else is asked again by the next run.
        return Asked(None, state^, calls, waited, r.remaining)


def select_due(ms: List[Migration], known: List[CiRow], now_us: Int64, limit: Int) -> List[Migration]:
    """The migrations to ask GitHub about now, newest first and at most
    `limit`: each change of Mojo version (once per repository and commit)
    no older than `MAX_AGE_DAYS` whose row isn't `settled`."""
    var final = Dict[String, Bool]()
    for ref r in known:
        if r.settled(now_us):
            final[_key(r.repo, r.sha)] = True
    var due = List[Migration]()
    var seen = Dict[String, Bool]()
    for ref m in ms:
        if m.kind != "mojo_version" or m.sha.byte_length() == 0:
            continue
        if now_us - m.at > Int64(MAX_AGE_DAYS) * DAY_US:
            continue
        var k = _key(m.repo, m.sha)
        if k in final or k in seen:
            continue
        seen[k] = True
        due.append(m.copy())
    for i in range(1, len(due)):
        var j = i
        while j > 0 and due[j - 1].at < due[j].at:
            due.swap_elements(j - 1, j)
            j -= 1
    while len(due) > limit:
        _ = due.pop()
    return due^


def merge_ci(var old: List[CiRow], new: List[CiRow]) -> List[CiRow]:
    """`old` with each row of `new` in place of the row of the same
    repository and commit (or added)."""
    var at = Dict[String, Int]()
    for i in range(len(old)):
        at[_key(old[i].repo, old[i].sha)] = i
    for ref r in new:
        var k = _key(r.repo, r.sha)
        var i = at.get(k, -1)
        if i >= 0:
            old[i] = r.copy()
        else:
            at[k] = len(old)
            old.append(r.copy())
    return old^


def ci_rows(b: RecordBatch) raises -> List[CiRow]:
    """The rows of a scanned `mojo.migration_ci` batch."""
    var c = List[Int]()
    for name in ["repo", "sha", "committed_at", "state", "runs", "passed", "failed", "checked_at"]:
        c.append(col(b, name))
    var out = List[CiRow]()
    for r in range(b.num_rows):
        out.append(
            CiRow(
                str_at(b.column(c[0]), r),
                str_at(b.column(c[1]), r),
                i64_at(b.column(c[2]), r),
                str_at(b.column(c[3]), r),
                i64_at(b.column(c[4]), r),
                i64_at(b.column(c[5]), r),
                i64_at(b.column(c[6]), r),
                i64_at(b.column(c[7]), r),
            )
        )
    return out^


def ci_batch(rows: List[CiRow]) raises -> RecordBatch:
    """`rows` as a batch of `mojo.migration_ci`."""
    var b = BatchBuilder(migration_ci_schema())
    var cs = b.roots.copy()
    for ref r in rows:
        b.add_str(cs[0], r.repo)
        b.add_str(cs[1], r.sha)
        b.add_int(cs[2], r.committed_at)
        b.add_str(cs[3], r.state)
        b.add_int(cs[4], r.runs)
        b.add_int(cs[5], r.passed)
        b.add_int(cs[6], r.failed)
        b.add_int(cs[7], r.checked_at)
    return b^.build()


def read_ci() raises -> List[CiRow]:
    """mojo.migration_ci's current snapshot; empty when the table doesn't
    exist yet."""
    var rows = List[CiRow]()
    var t = try_load("mojo", "migration_ci")
    if not t or not t.value().metadata.has_current_snapshot:
        return rows^
    for b in t.value().scan().to_batches():
        for ref r in ci_rows(b):
            rows.append(r.copy())
    return rows^


def by_repo(rows: List[CiRow]) -> Dict[String, List[CiRow]]:
    """`rows` by repository, for the repo pages."""
    var out = Dict[String, List[CiRow]]()
    for ref r in rows:
        if r.repo not in out:
            out[r.repo] = List[CiRow]()
        try:
            out[r.repo].append(r.copy())
        except:
            pass
    return out^


def ci_at(rows: List[CiRow], sha: String) -> Optional[CiRow]:
    """The row of commit `sha` among a repository's, if it has one."""
    for ref r in rows:
        if r.sha == sha:
            return r.copy()
    return None


@fieldwise_init
struct VersionCi(Copyable, Movable):
    """Of the repositories that moved to a Mojo version, how many ran their
    own CI on the commit that moved them, and what it said."""

    var version: String
    var moved: Int
    """Repositories with a commit that moved them to the version."""
    var passed: Int
    var failed: Int
    var failed_repos: List[String]
    """Those whose CI failed, by name."""

    def ran(self) -> Int:
        return self.passed + self.failed


def ci_by_version(ms: List[Migration], rows: List[CiRow]) -> List[VersionCi]:
    """`VersionCi` per Mojo version moved to (`to_value`), newest version
    first, for the versions some repository's CI ran on. A repository counts
    once per version, by its latest commit that moved it there and has a
    `passed` or `failed` row. `ms` is oldest first (`model.migrations`)."""
    var state = Dict[String, String]()
    for ref r in rows:
        if r.state == "passed" or r.state == "failed":
            state[_key(r.repo, r.sha)] = r.state
    # Per version and repository: what its CI said, or "" for a move with no
    # answer. A later move replaces an earlier one only if it has an answer.
    var latest = Dict[String, String]()
    for ref m in ms:
        if m.kind != "mojo_version" or m.to_value.byte_length() == 0:
            continue
        var k = String(m.to_value, " ", m.repo)
        var s = state.get(_key(m.repo, m.sha), String())
        if s.byte_length() > 0 or k not in latest:
            latest[k] = s
    var at = Dict[String, Int]()
    var all = List[VersionCi]()
    for e in latest.items():
        var parts = e.key.split(" ")
        var version = String(parts[0])
        var i = at.get(version, -1)
        if i < 0:
            i = len(all)
            at[version] = i
            all.append(VersionCi(version, 0, 0, 0, List[String]()))
        all[i].moved += 1
        if e.value == "passed":
            all[i].passed += 1
        elif e.value == "failed":
            all[i].failed += 1
            all[i].failed_repos.append(String(parts[1]))
    var out = List[VersionCi]()
    for ref v in all:
        if v.ran() == 0:
            continue
        var x = v.copy()
        sort(x.failed_repos)
        out.append(x^)
    for i in range(1, len(out)):
        var j = i
        while j > 0 and compare_versions(out[j - 1].version, out[j].version) < 0:
            out.swap_elements(j - 1, j)
            j -= 1
    return out^
