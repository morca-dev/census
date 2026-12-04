"""Asks GitHub what each repository's own CI said of the commits that moved it to another Mojo version, into mojo.migration_ci.

Daily partitions from 2026-11-30, each filled at 09:00 UTC for that day
(`fire=Current`), an hour after mojo_issues so the two don't share an hour
of GitHub's rate limit. For each `mojo_version` row of `mojo.migrations`
no older than 270 days that has no settled answer yet, the step asks for
the workflow runs on its commit
(`GET /repos/{owner}/{repo}/actions/runs?head_sha=…`): one request a
commit. A commit is asked again each day until it is three days old and
none of its runs is still going, and never after. A day's run merges the
answers into the table and rewrites it (`replace.replace_files`): one row
per repository and commit, as GitHub had it last (`ci.mojo`).

Newest commits first, at most MOJO_CI_MAX_REQUESTS (1500) a run; what's
left comes the next day, so a first run over a year of migrations takes a
few days. A rate limit is waited out for at most MOJO_CI_MAX_WAIT seconds
(3900) in all.

    GITHUB_TOKEN=... ./build/mojo_ci run --partitions 2026-11-30
"""

from std.os import getenv, setenv

from morca import Cron, Ctx, Current, Daily, Day, Mapped, Pipeline, Step, morca_main
from morca.civil import now
from morca.tables import ensure_table, scan, table

from ci import CiRow, ci_batch, ci_of, ci_rows, merge_ci, select_due
from cols import col, i64_at, str_at
from lake import MIGRATIONS, MIGRATION_CI, migration_ci_schema
from model import Migration
from replace import replace_files


def _migrations(mut ctx: Ctx) raises -> List[Migration]:
    """Every row of `mojo.migrations` (at the step's pinned snapshot)."""
    var out = List[Migration]()
    var t = table(ctx, MIGRATIONS)
    for b in scan(ctx, t).to_batches():
        var c_repo = col(b, "repo")
        var c_sha = col(b, "sha")
        var c_at = col(b, "committed_at")
        var c_kind = col(b, "kind")
        var c_from = col(b, "from_value")
        var c_to = col(b, "to_value")
        for r in range(b.num_rows):
            out.append(
                Migration(
                    str_at(b.column(c_repo), r),
                    str_at(b.column(c_sha), r),
                    i64_at(b.column(c_at), r),
                    str_at(b.column(c_kind), r),
                    str_at(b.column(c_from), r),
                    str_at(b.column(c_to), r),
                )
            )
    return out^


def fetch(mut ctx: Ctx, d: Day) raises -> Int:
    """Asks GitHub about the commits that are due, merges the answers into
    mojo.migration_ci and rewrites the table. Returns the commits answered."""
    var ms = _migrations(ctx)
    var t = ensure_table(ctx, MIGRATION_CI, migration_ci_schema())
    var max_wait = Int(getenv("MOJO_CI_MAX_WAIT", "3900"))
    var limit = Int(getenv("MOJO_CI_MAX_REQUESTS", "1500"))

    # The current rows, and the files they are in: the commit below removes
    # every file, so the rows read must add up to what the files hold.
    var old = List[CiRow]()
    var files = List[String]()
    var file_rows = Int64(0)
    if t.metadata.has_current_snapshot:
        for task in scan(ctx, t).plan_files():
            files.append(task.data_file.file_path)
            file_rows += task.data_file.record_count
        for b in scan(ctx, t).to_batches():
            for ref r in ci_rows(b):
                old.append(r.copy())
        if Int64(len(old)) != file_rows:
            raise Error(MIGRATION_CI, ": read ", len(old), " rows but its files hold ", file_rows)

    var due = select_due(ms, old, now() * 1_000_000, limit)
    var fetched = List[CiRow]()
    var calls = 0
    var waited = 0
    var remaining = -1
    var states = Dict[String, Int]()
    for ref m in due:
        var a = ci_of(m, max_wait - waited)
        calls += a.calls
        waited += a.waited_s
        remaining = a.remaining
        if not a.row:
            states[a.error] = states.get(a.error, 0) + 1
            ctx.log(String(m.repo, " ", m.sha, ": ", a.error))
            continue
        var state = a.row.value().state
        states[state] = states.get(state, 0) + 1
        fetched.append(a.row.value().copy())
    var summary = String()
    for e in states.items():
        summary += String(" ", e.key, "=", e.value)
    ctx.log(String(
        String(d), ": ", len(due), " commits in ", calls, " requests (",
        waited, " s waiting on the rate limit; ", remaining, " left):", summary,
    ))
    if len(fetched) == 0:
        ctx.log("nothing answered; nothing to commit")
        return 0
    var before = len(old)
    var rows = merge_ci(old^, fetched)
    # One `overwrite` snapshot removing `files` and adding `rows`; safe
    # because one run writes the table at a time (max_runs 1).
    var id = replace_files(ctx, t, files, [ci_batch(rows)])
    ctx.log(String(MIGRATION_CI, " ", before, " -> ", len(rows), " rows; snapshot ", id))
    return len(fetched)


# `Mapped`: once per partition, here a `Day`. No dista task: the requests
# are made one at a time by the step itself, within GitHub's rate limit.
comptime Fetch = Step[
    "fetch",
    Day,
    Int,
    fetch,
    Mapped,
    retries=1,
    reads=[MIGRATIONS, MIGRATION_CI],
    # replaces=: a rerun rewrites the table (replace.replace_files) rather
    # than adding rows again, so `morca backfill --rerun` needs no
    # --allow-append.
    replaces=[MIGRATION_CI],
]
# A day's run asks about whatever is due, so a missed day needs no catch-up.
comptime MojoCi = Pipeline[
    "mojo_ci",
    Fetch,
    partitions=Daily["2026-11-30"],
    schedule=Cron["0 9 * * *"],
    fire=Current,
    catchup=False,
]


def main() raises:
    if not getenv("MORCA_WAREHOUSE"):
        _ = setenv("MORCA_WAREHOUSE", "build/warehouse")
    morca_main[MojoCi]()
