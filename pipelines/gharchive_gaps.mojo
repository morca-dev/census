"""Loads a day of GH Archive again when an hour it was loaded without is
published after all. A sensor on gharchive.missing_hours: each day gharchive
loads with an hour missing starts a run, which looks for the hour's file at
once, then every 6 hours for the hour's first two days, then daily, and
gives up 14 days after the hour.

Between looks the run is deferred (`morca.step.defer`), which is neither a
failure nor a retry: it doesn't alert or count for the watchdog, and the
run's page says when it looks next. Each look is a HEAD request per missing
hour.

The day is loaded once all its missing hours are there, by gharchive's own
step (`gharchive.load`), which replaces the day's rows in the three index
tables with one commit each, so mojo_repos and mojo_activity follow as they
do after gharchive. If some hours never come, the day is loaded with those
that did when the last of the others is given up on. The rows of
`gharchive.missing_hours` then say `filled` or `gave_up`.

It loads the day itself, rather than starting gharchive, because gharchive
writes the table this reads: reading something back from here would be a
cycle, which `morca register` refuses.

    ./build/gharchive_gaps run --partitions 2026-12-23

`GHARCHIVE_GAP_DAYS` (14) is when it gives up. It needs gharchive's settings
(`GHARCHIVE_EVENTS=off`, `GHARCHIVE_OPENDIGGER_FROM`, `GHARCHIVE_PARALLEL`).
"""

from std.os import getenv, setenv

from morca import Ctx, Daily, Day, Mapped, Pipeline, Step, morca_main
from morca.civil import now
from morca.step import defer
from morca.tables import ensure_table, scan

from days import days_of
from gaps import (
    FILLED,
    GAVE_UP,
    MissingHour,
    give_up_seconds,
    hour_end,
    missing_batch,
    missing_rows,
    next_look,
    open_hours,
    published,
    settle,
)
from gharchive import GhTasks, load
from lake import CANDIDATES, EVENTS, GH_RELEASES, MISSING_HOURS, REPO_HOUR, missing_hours_schema
from replace import replace_files


def fill_day(mut ctx: Ctx, d: Day) raises -> Int64:
    """Loads the day again if its missing hours are published, defers if
    some may still come. Returns the events loaded, 0 if none were."""
    var day = String(d)
    var t = ensure_table(ctx, MISSING_HOURS, missing_hours_schema())
    var rows = List[MissingHour]()
    var files = List[String]()
    var held = Int64(0)
    if t.metadata.has_current_snapshot:
        for task in scan(ctx, t).plan_files():
            files.append(task.data_file.file_path)
            held += task.data_file.record_count
        for b in scan(ctx, t).to_batches():
            rows.extend(missing_rows(b))
    # The commit below removes every file, so all their rows must be here.
    if Int64(len(rows)) != held:
        raise Error(MISSING_HOURS, ": read ", len(rows), " rows but its files hold ", held)

    var hours = open_hours(rows, days_of(day))
    if len(hours) == 0:
        ctx.log(String(day, ": no hour is missing"))
        return 0
    var at = Int(now())
    var found = 0
    var wait = 0
    var waiting = String()
    for ref m in hours:
        if published(m.url):
            m.status = FILLED
            found += 1
            continue
        m.status = GAVE_UP
        var age = at - hour_end(m.day, m.hour)
        if age < give_up_seconds():
            var next = next_look(age)
            wait = min(wait, next) if wait else next
            waiting.write(", " if waiting else "", m.hour)
    if wait:
        raise defer(wait, String(
            day, ": the archive still has no file for hour ", waiting
        ))

    var events = Int64(0)
    if found:
        events = load(ctx, d, False)
    for ref m in hours:
        m.settled_at = Int64(at) * 1_000_000
        ctx.log(String(day, " hour ", m.hour, ": ", m.status))
    _ = replace_files(ctx, t, files, [missing_batch(settle(rows, hours))])
    return events


# The same tasks and tables as gharchive's step, declared as it declares them
# (writes=); replaces= is for gharchive.missing_hours, rewritten whole.
comptime FillDay = Step[
    "fill_day",
    Day,
    Int64,
    fill_day,
    Mapped,
    retries=2,
    reads=[MISSING_HOURS],
    writes=[EVENTS, CANDIDATES, REPO_HOUR, GH_RELEASES],
    replaces=[MISSING_HOURS],
]
comptime GhArchiveGaps = Pipeline[
    "gharchive_gaps",
    FillDay,
    tasks=GhTasks,
    partitions=Daily["2023-01-01"],
    sensor=True,
    max_runs=1,
    workers=8,
]


def main() raises:
    if not getenv("MORCA_WAREHOUSE"):
        _ = setenv("MORCA_WAREHOUSE", "build/warehouse")
    morca_main[GhArchiveGaps]()
