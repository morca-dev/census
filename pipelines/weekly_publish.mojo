"""Publishes a week's issue of This Week in Mojo again, after its text was
edited: the editor's text as saved now, around the same sections the issue
went out with, becomes the week's newest issue on the site, and the week's
draft in Kit is updated with it unless it was edited in Kit, scheduled or
sent. Weekly partitions from 2026-W46, never on a schedule: "Publish again"
at /editor/weekly/<week> starts it, or `morca start weekly_publish <week>`.
No model is asked and nothing is sent.

`publish_issue` reads the week's text (`issue_text`; the usual sections in
the usual order without one) and the sections weekly_digest recorded for
its newest issue (`digest.sections`), and appends the issue to
`digest.editions`; the site shows the newest of that and `digest.issues`. A week whose issue would be the same gets no new row. A
week weekly_digest hasn't published, or published before it recorded
sections, is refused: run weekly_digest for it.

`update_kit` then finds the week's broadcast (`digest.broadcasts`) and,
with `KIT_API_KEY` (production only), reads it from Kit. While it is an
unscheduled draft with the content last put in it, it gets the new issue's
(`kit.update_body`); otherwise it is left alone. Either way a row in
`digest.kit_updates` says how it stands, which the editor's page shows. A
week without a broadcast gets none here.
"""

from std.os import getenv, setenv

from morca import Ctx, Mapped, Pipeline, Step, Week, Weekly, morca_main
from morca.civil import now
from morca.tables import BatchBuilder, append, ensure_table, scan, table

from cols import col, i64_at, str_at
from fetch import kit
from issue import issue_title, markdown_html
from issue_text import default_text, fill, load_text, problems, summary_of, week_start
from kit import content_html, kit_error, parse_broadcast, update_body
from lake import (
    DIGEST_BROADCASTS,
    DIGEST_EDITIONS,
    DIGEST_ISSUES,
    DIGEST_KIT_UPDATES,
    DIGEST_SECTIONS,
    digest_broadcasts_schema,
    digest_issues_schema,
    exists,
)
from sections import ISSUE, Sections, take_sections
from spotlight_queue import queue_root


@fieldwise_init
struct Issue(Copyable, Movable):
    """A row of `digest.issues`."""

    var id: String
    var at: Int64
    var title: String
    var summary: String
    var markdown: String
    var html: String
    var model: String


def _there(dataset: String) raises -> Bool:
    return exists("digest", String(dataset[byte = 7:]))


def _issue(mut ctx: Ctx, week: String, id: String = "") raises -> Optional[Issue]:
    """The week's newest issue, or the one with `id`."""
    var out: Optional[Issue] = None
    for dataset in [DIGEST_ISSUES, DIGEST_EDITIONS]:
        if not _there(dataset):
            continue
        var t = table(ctx, dataset)
        if not t.metadata.has_current_snapshot:
            continue
        for b in scan(ctx, t).to_batches():
            var iw = col(b, "week")
            var iid = col(b, "issue_id")
            var iat = col(b, "created_at")
            var ititle = col(b, "title")
            var isum = col(b, "summary")
            var imd = col(b, "markdown")
            var ihtml = col(b, "html")
            var imodel = col(b, "model")
            for r in range(b.num_rows):
                if str_at(b.column(iw), r) != week or (id and str_at(b.column(iid), r) != id):
                    continue
                var at = i64_at(b.column(iat), r)
                if out and out.value().at >= at:
                    continue
                out = Issue(
                    str_at(b.column(iid), r), at, str_at(b.column(ititle), r), str_at(b.column(isum), r),
                    str_at(b.column(imd), r), str_at(b.column(ihtml), r), str_at(b.column(imodel), r),
                )
    return out^


def publish_issue(mut ctx: Ctx, week: Week) raises -> String:
    """Appends the week's issue with its text as it is now; returns the
    week."""
    var name = String(week)
    var got: Optional[Sections] = None
    if exists("digest", "sections"):
        var t = table(ctx, DIGEST_SECTIONS)
        if t.metadata.has_current_snapshot:
            for b in scan(ctx, t).to_batches():
                take_sections(got, b, name)
    var last = _issue(ctx, name)
    if not last or not got or got.value().source != ISSUE:
        raise Error(name, ": no published issue with its sections recorded; run weekly_digest for it")
    ref s = got.value().by_name
    var text = default_text()
    var mine = load_text(queue_root(), name)
    if mine:
        text = mine.value().text.copy()
        ctx.log(String(name, ": around the editor's text, saved by ", mine.value().saved_by))
        for p in problems(text):
            ctx.log(String(name, ": ", p))
    var body = fill(text, s)
    if not body.strip():
        raise Error(name, ": the issue would be empty")
    if body == last.value().markdown:
        ctx.log(String(name, ": the same as issue ", last.value().id, ", no other"))
        return name
    var at = now()
    var id = String(name, "-", at)
    var t = ensure_table(ctx, DIGEST_EDITIONS, digest_issues_schema())
    var b = BatchBuilder(digest_issues_schema())
    var c = b.roots.copy()
    b.add_str(c[0], name)
    b.add_str(c[1], id)
    b.add_int(c[2], at * 1_000_000)
    b.add_str(c[3], issue_title(week_start(week)))
    b.add_str(c[4], summary_of(body, s.get("intro", String())))
    b.add_str(c[5], body)
    b.add_str(c[6], markdown_html(body))
    b.add_str(c[7], last.value().model)
    _ = append(ctx, t, [b^.build()])
    ctx.log(String(name, ": issue ", id, " in place of ", last.value().id))
    return name


def _record(
    mut ctx: Ctx, week: String, issue_id: String, id: Int64, subject: String, how: String
) raises:
    var t = ensure_table(ctx, DIGEST_KIT_UPDATES, digest_broadcasts_schema())
    var b = BatchBuilder(digest_broadcasts_schema())
    var c = b.roots.copy()
    b.add_str(c[0], week)
    b.add_str(c[1], issue_id)
    b.add_int(c[2], id)
    b.add_int(c[3], now() * 1_000_000)
    b.add_str(c[4], subject)
    b.add_str(c[5], how)
    _ = append(ctx, t, [b^.build()])


def update_kit(mut ctx: Ctx, week: String) raises -> Int:
    """Puts the week's newest issue in its draft broadcast, if that is still
    as it was left; returns how many it updated (0 or 1)."""
    if not getenv("KIT_API_KEY"):
        ctx.log(String(week, ": KIT_API_KEY is not set, Kit isn't looked at"))
        return 0
    # The week's newest row: the broadcast, and the issue it holds.
    var id = Int64(0)
    var held = String()
    var at = Int64(-1)
    for dataset in [DIGEST_BROADCASTS, DIGEST_KIT_UPDATES]:
        if not _there(dataset):
            continue
        var t = table(ctx, dataset)
        if not t.metadata.has_current_snapshot:
            continue
        for b in scan(ctx, t).to_batches():
            var iw = col(b, "week")
            var iid = col(b, "broadcast_id")
            var iissue = col(b, "issue_id")
            var iat = col(b, "created_at")
            for r in range(b.num_rows):
                if str_at(b.column(iw), r) == week and i64_at(b.column(iat), r) > at:
                    at = i64_at(b.column(iat), r)
                    id = i64_at(b.column(iid), r)
                    held = str_at(b.column(iissue), r)
    if id == 0:
        ctx.log(String(week, ": no broadcast in Kit to update"))
        return 0
    var was = _issue(ctx, week, held)
    var new = _issue(ctx, week)
    if not was or not new:
        raise Error(week, ": issue ", held, " of broadcast ", id, " isn't in digest.issues or digest.editions")
    if new.value().id == held:
        ctx.log(String(week, ": broadcast ", id, " already has issue ", held))
        return 0
    var path = String("/broadcasts/", id)
    var r = kit("GET", path)
    if r.status == 404:
        ctx.log(String(week, ": broadcast ", id, " is no longer in Kit"))
        _record(ctx, week, held, id, new.value().title, "kept: not in Kit")
        return 0
    if r.status != 200:
        raise Error(week, ": reading broadcast ", id, ": ", kit_error(r.status, r.body))
    var there = parse_broadcast(r.body)
    var why = there.kept(content_html(week, was.value().html), content_html(week, new.value().html))
    if why:
        ctx.log(String(week, ": broadcast ", id, " (", there.status, ") left as it is, ", why))
        _record(ctx, week, held, id, there.subject, why)
        return 0
    r = kit("PUT", path, update_body(
        there, week, new.value().id, was.value().summary, new.value().summary, new.value().html,
    ))
    if r.status != 200:
        raise Error(week, ": updating broadcast ", id, ": ", kit_error(r.status, r.body))
    _record(ctx, week, new.value().id, id, there.subject, "updated")
    ctx.log(String(week, ": draft broadcast ", id, " now has issue ", new.value().id))
    return 1


# `writes=`: every issue is kept, and the console serves the newest.
comptime PublishIssue = Step[
    "publish_issue",
    Week,
    String,
    publish_issue,
    Mapped,
    retries=1,
    reads=[DIGEST_SECTIONS, DIGEST_ISSUES, DIGEST_EDITIONS],
    writes=[DIGEST_EDITIONS],
]
# A retry is safe: an update sent twice is the same update, and one that
# Kit took before the row was written is recognised by its content.
comptime UpdateKit = Step[
    "update_kit",
    String,
    Int,
    update_kit,
    Mapped,
    after=PublishIssue,
    retries=1,
    reads=[DIGEST_ISSUES, DIGEST_EDITIONS, DIGEST_BROADCASTS, DIGEST_KIT_UPDATES],
    writes=[DIGEST_KIT_UPDATES],
]
comptime WeeklyPublish = Pipeline[
    "weekly_publish",
    PublishIssue,
    UpdateKit,
    partitions=Weekly["2026-W46"],
]


def main() raises:
    if not getenv("MORCA_WAREHOUSE"):
        _ = setenv("MORCA_WAREHOUSE", "build/warehouse")
    morca_main[WeeklyPublish]()
