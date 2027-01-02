"""Makes the sections of This Week in Mojo each night for the week under
way, as they would stand if the issue went out now, so the editor writing
the week's text (/editor/weekly) sees them in the preview and can take one
over. Daily partitions from 2026-12-28, at 07:30 UTC for the week the day
before is in, so Monday's run shows the whole week that just ended, hours
before weekly_digest publishes it. It only adds to `digest.sections`:
nothing is published or sent, and Monday's issue is made afresh.

The sections are made as weekly_digest makes them (its docstring says
how), from the facts so far: modular/modular's commits and changelogs since
Monday (`modularweek`), drafted by GLM 5.3 in one request (5 to 11 cents,
less early in the week), the census's counts (`ecosystem.week_facts`, stars
from the counts so far), mojo-forge's packages and the followed blogs'
posts, and what the forum talked about so far, summarized by GLM 5.3 in a
second request. The spotlight is there only when the editor's queue has one for the
week; the one weekly_digest would write itself is left for Monday. A week
with no facts yet gets its counted sections and no intro.

The editor's text isn't read or changed here. By hand, to make the
sections again now: `morca backfill --rerun --allow-append weekly_preview
<today>`.

    MODULAR_API_KEY=... ./build/weekly_preview run --partitions 2026-12-30
"""

from std.os import getenv, setenv

from morca import Cron, Ctx, Current, Daily, Day, Mapped, Pipeline, Step, morca_main
from morca.civil import now
from morca.tables import BatchBuilder, append, ensure_table, scan, table

from cols import col, str_at
from days import days_of
from draft import Draft, draft_week
from ecosystem import week_facts
from forum import forum_week
from issue_text import week_at, week_start
from lake import (
    COMMITS,
    DIGEST_BLOG_POSTS,
    DIGEST_SECTIONS,
    DIGEST_SPOTLIGHTS,
    FORGE_PACKAGES,
    RELEASES,
    REPO_STATS,
    REPOS,
    digest_sections_schema,
    exists,
)
from modularweek import read_week
from sections import PREVIEW, Sections, add_sections, generated, read_blogs
from spotlight import clean_text, pick_queued, spotlight_markdown, week_data
from spotlight_queue import load_all, queue_root


def _queued_spotlight(mut ctx: Ctx, start: Int64) raises -> String:
    """The section of the queued spotlight weekly_digest would take, ""
    when it would pick one itself."""
    var used = Dict[String, Bool]()
    if exists("digest", "spotlights"):
        var t = table(ctx, DIGEST_SPOTLIGHTS)
        if t.metadata.has_current_snapshot:
            for b in scan(ctx, t).to_batches():
                var istatus = col(b, "status")
                var irepo = col(b, "repo")
                for r in range(b.num_rows):
                    if str_at(b.column(istatus), r) == "ok":
                        used[str_at(b.column(irepo), r).lower()] = True
    var queue = load_all(queue_root())
    var d = week_data(start)
    var k = pick_queued(queue, d, used)
    if k < 0:
        return String()
    var repo = d.current(queue[k].repo)
    ctx.log(String("spotlight: ", repo, ", from the queue"))
    return spotlight_markdown(d.libs[d.lib_at[repo]], now() * 1_000_000, clean_text(queue[k].text))


def preview(mut ctx: Ctx, d: Day) raises -> Int:
    """Appends the sections of the week the day before `d` is in to
    `digest.sections`; returns how many."""
    var week = week_at(Int64(days_of(String(d)) - 1) * 86400)
    var name = String(week)
    var start = week_start(week)
    var at = now()
    var end = min(at, start + 7 * 86400)
    if end <= start:
        raise Error(name, " hasn't begun")
    var ended = end == start + 7 * 86400
    var t = ensure_table(ctx, DIGEST_SECTIONS, digest_sections_schema())
    var got = read_week(start, end)
    ctx.log(String(name, ": ", got.commits, " commits on main so far, ", len(got.facts), " facts"))
    var eco = week_facts(start, so_far=not ended)
    var blogs = read_blogs(ctx).markdown(start)
    var draft = Draft(String(), [], [], 0)
    if len(got.facts) > 0:
        var a = draft_week(name, start, got.facts)
        if not a.draft:
            raise Error(name, ": no draft after ", a.calls, " requests: ", a.error)
        draft = a.draft.value().copy()
        ctx.log(String(name, ": ", draft.bullets(), " bullets, ", a.calls, " requests, $", a.usd()))
    var made = generated(draft, got.facts, eco, blogs)
    var f = forum_week(start, end)
    if f.error:
        ctx.log(String("forum: no section: ", f.error))
    ctx.log(String("forum: ", f.posts, " posts in ", f.threads, " threads, ", f.lines, " in the section"))
    made["forum"] = f.markdown.copy()
    var spot = _queued_spotlight(ctx, start)
    if spot:
        made["spotlight"] = spot
    var n = len(made)
    var b = BatchBuilder(digest_sections_schema())
    add_sections(b, name, Sections(at * 1_000_000, PREVIEW, made^))
    _ = append(ctx, t, [b^.build()])
    return n


# `writes=`, not `replaces=`: each night's sections are kept, and the
# newest are the ones shown.
comptime Preview = Step[
    "preview",
    Day,
    Int,
    preview,
    Mapped,
    retries=1,
    reads=[REPOS, COMMITS, REPO_STATS, RELEASES, FORGE_PACKAGES, DIGEST_BLOG_POSTS, DIGEST_SPOTLIGHTS],
    writes=[DIGEST_SECTIONS],
]
# After the night's counts (mojo_forge at 05:30 UTC, mojo_stats at 06:00).
# It shows the week as it is now, so a missed night needs no catch-up.
comptime WeeklyPreview = Pipeline[
    "weekly_preview",
    Preview,
    partitions=Daily["2026-12-28"],
    schedule=Cron["30 7 * * *"],
    fire=Current,
    catchup=False,
]


def main() raises:
    if not getenv("MORCA_WAREHOUSE"):
        _ = setenv("MORCA_WAREHOUSE", "build/warehouse")
    morca_main[WeeklyPreview]()
