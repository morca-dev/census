"""Checks every morning that mojo_activity is keeping up, and fails when it
isn't, so the scheduler's run-failed alert reaches the phone through ntfy:
one alert a day, at 05:15 Pacific, for as long as mojo.activity's newest
day is more than `activitywatch.BEHIND_DAYS` days old. Production only (morca.dev.toml
leaves it off: the dev stack's mojo_activity is paused). It writes nothing.

mojo_activity counts each repository's stars, pushes and releases per day
from GH Archive into mojo.activity and mojo.releases. When it stops (a
pause, a run that keeps failing, a sensor that doesn't fire), the console's
rising list and This Week in Mojo's stars and releases go quiet without an
error anywhere, which is what this catches. The message names the newest
day and how far behind it is; the fix is on the mojo_activity pipeline's
page.
"""

from std.os import getenv, setenv

from morca import Cron, Ctx, Current, Daily, Day, Mapped, Pipeline, Step, morca_main
from morca.civil import now
from morca.tables import scan, table

from cols import col, i32_at
from activitywatch import behind
from days import day_text
from lake import ACTIVITY

def newest_day(mut ctx: Ctx) raises -> Int:
    """mojo.activity's newest `day` (days since 1970-01-01), -1 when it has
    no rows."""
    var t = table(ctx, ACTIVITY)
    var newest = -1
    if not t.metadata.has_current_snapshot:
        return newest
    for b in scan(ctx, t).select(["day"]).to_batches():
        var c = col(b, "day")
        for r in range(b.num_rows):
            newest = max(newest, Int(i32_at(b.column(c), r)))
    return newest


def check(mut ctx: Ctx, day: Day) raises -> Int:
    """Fails with `behind`'s message when mojo.activity is behind; returns
    how many days old its newest day is."""
    var today = Int(now() // 86400)
    var newest = newest_day(ctx)
    var why = behind(newest, today)
    if why:
        raise Error(why)
    ctx.log(String("mojo.activity is current: newest day ", day_text(Int64(newest))))
    return today - newest


comptime Check = Step["check", Day, Int, check, Mapped, reads=[ACTIVITY]]
# Once a day for that day (`fire=Current`), no catch-up: a missed morning
# needs no alert of its own. No retries: the alert is the point, and the
# data won't change in minutes.
comptime ActivityWatch = Pipeline[
    "activity_watch",
    Check,
    partitions=Daily["2026-12-12"],
    schedule=Cron["15 5 * * *", "America/Los_Angeles"],
    fire=Current,
    catchup=False,
    run_retries=0,
]


def main() raises:
    if not getenv("MORCA_WAREHOUSE"):
        _ = setenv("MORCA_WAREHOUSE", "build/warehouse")
    morca_main[ActivityWatch]()
