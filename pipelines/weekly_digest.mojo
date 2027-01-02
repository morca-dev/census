"""Writes each week's issue of This Week in Mojo, for an editor to review
before it is sent: a section on what changed in Mojo and MAX in
modular/modular, drafted by GLM 5.3 on Modular Cloud from the week's facts
(`digest.modular` to `digest.drafts`), and a section on the ecosystem the
census sees (new libraries, rising ones, releases, packages on mojo-forge),
counted from its tables with no model (`digest.ecosystem`), with a
spotlight on one community library, a different one each week: the
editor's queued choice with the highest priority, else the most active
library, written up by GLM 5.3 (`digest.spotlights`), what the Modular
forum talked about, summarized by GLM 5.3 (`digest.forum`), and the week's
posts on the blogs the editor follows (`digest.blog_posts`, which
blog_feeds fills daily). Each section goes where the editor's own text for
the week (written in the console at /editor/weekly) has its placeholder,
or in the usual order when there is no text. The assembled issue goes to
`digest.issues`, which the console serves at /weekly and in
/weekly/feed.xml. The newest week's issue is then made a draft broadcast
in Kit, at most one per week (`digest.broadcasts`), so nothing is sent
until someone sends it from Kit. Weekly
partitions (ISO weeks, Monday to Sunday UTC) from 2026-W46, scheduled for
Mondays at 04:30 Pacific for the week that just ended, so the issue is
on the site by about 05:05; a past week is redone by hand, which adds a
newer issue for it.

By hand, for a range of weeks:

    MODULAR_API_KEY=... WEEKLY_DRAFTS_DIR=weekly \\
        ./build/weekly_digest run --partitions 2026-W46..2026-W49

`modular_week` runs once per week. It fetches main into a clone without
file contents (`modularweek.read_week`) and reads the week's first-parent
commits with the paths they changed. A commit under `Mojo/` or `max/` is a
fact with the product and area most of its files are in
(`weekdigest.area_rules`: for Mojo stdlib, language, tooling, gpu, python
and docs; for MAX kernels, models, python, engine and docs); a lockfile
pin is the nightly it names; the rest (the compiler's shared libraries,
Bazel, CI) is left out. The Mojo and MAX nightly changelogs are compared
between the last commit before the week and the week's last one, and each
entry that is new or changed is a fact (a changed one as the words it
gained and lost; one only wrapped differently is none). A week's rows replace the ones an
earlier run of that week wrote.

`ecosystem_week` runs once per week, after it (`ecosystem.week_facts`):
libraries whose first Mojo commit is in the week, how many had commits
(mojo.commits), the stars gained and the libraries that gained the most
(the daily counts in mojo.repo_stats, Monday to Monday), the releases
GH Archive has, listed but not counted, and the packages new or updated on
mojo-forge (mojo.forge_packages, which mojo_forge fills daily), incidental
Mojo repos left out, as the console counts them. A library without a
description on GitHub gets the first sentence of its README. A week's rows replace the
ones an earlier run wrote.

`spotlight` runs once per run, after it, over its weeks, oldest first
(`spotlight`). It first takes the editor's queue (`spotlight_queue`,
edited in the console at /editor/spotlights): the entry with the highest
priority whose library no week has had, its text as the editor wrote it.
With none left, it ranks the libraries busy in the week (commits in the
week, stars gained) and takes the best one that no week has had as its
spotlight, then has GLM 5.3 write two short paragraphs about it from the
census's numbers, the week's commit subjects and its README. Each attempt
is a row in `digest.spotlights`; a week whose spotlight is written keeps
it on a rerun, and one the model gave nothing usable for goes without
(the step doesn't fail), to be tried again on the next run of the week.

`forum` runs once per run, after it (`forum_section`): for each week it reads the
week's posts on forum.modular.com, and GLM 5.3 picks up to eight threads and
says in a sentence or two what each was about. The titles, links and
counts are the forum's. Each attempt is a row in `digest.forum`; a week whose
section is written keeps it on a rerun. A forum that doesn't answer or a
model that gives nothing usable leaves the issue without the section, and
doesn't fail the step.

`draft_issue` runs once per run, over its weeks. For each it sends the
week's facts, with their ids, to GLM 5.3 on Modular Cloud (`draft`), which answers
with an intro and bullets for Mojo and for MAX as JSON, breaking changes
first and renames grouped, every bullet naming the fact ids it rests on. A bullet that names no fact of the week
is dropped, and the links in the Markdown are made from the ids. The
prompt, the model's answer and the Markdown are appended to
`digest.drafts`, so a week drafted again keeps its earlier drafts. Each draft is
also assembled with the week's ecosystem section into an issue, as
Markdown and HTML, appended to `digest.issues`, with the week's spotlight
between the two sections, the forum's after them and the Blogs section last: the posts of
`digest.blog_posts` published in the week (Monday to Sunday UTC, as the
rest), by blog in the editor's order, less those the editor hid at
/editor/blogs (`blog_list`, read as the step runs), and none of it when
there are none. They aren't sent to the model.

The issue's body is the editor's text for the week (`issue_text`, saved at
/editor/weekly/<week>, read as the step runs) with each placeholder line
(`{{mojo}}`) replaced by its section; every other line is published as
written. A section whose placeholder the editor took out is left out. A
week with no text gets every section in the usual order. A text that is
there but doesn't read fails the step, as Kit's draft is made only once.
The issue's summary is its first paragraph. The sections as they went in
are appended to `digest.sections`: weekly_publish puts them around the
text again when the editor changes it after the issue is out. A week without facts gets a row saying so, no file and no issue; a week whose two requests gave no
draft fails the step.

`kit_broadcast` runs once per run, after `draft_issue`, and only for a
week of the run that ended in the last seven days: on the Monday run, the
week that just ended; a backfill of older weeks makes no broadcast. With
`KIT_API_KEY` (production only; without it the step logs and does
nothing) it makes the week's newest issue a draft broadcast in Kit
(`kit`), unless the week already has one: a row in `digest.broadcasts`, or
a broadcast in Kit with the issue's subject, which it then records. So a
week redone by hand keeps the draft Kit has (weekly_publish updates it),
and a week whose draft was
deleted in Kit gets no other until its row is deleted too. Nothing is
sent: an editor reviews the draft and sends it from Kit.
"""

from std.os import getenv, setenv

from dista import Seq
from morca import Cron, Ctx, Gather, Mapped, Pipeline, Previous, Step, Week, Weekly, morca_main
from morca.civil import now
from morca.tables import BatchBuilder, append, ensure_table, scan, table

from cols import bool_at, col, i64_at, str_at
from command import make_dirs
from fetch import kit
from forum import forum_week
from draft import MODEL, draft_week, render
from ecosystem import EcoFact, ecosystem_markdown, week_facts
from issue import issue_title, markdown_html
from issue_text import default_text, fill, load_text, problems, summary_of, week_start
from kit import broadcast_body, broadcast_id, find_subject, kit_error
from readme import readme
from spotlight import (
    SYSTEM as SPOTLIGHT_SYSTEM,
    candidates,
    clean_text,
    pick_queued,
    material,
    spotlight_markdown,
    week_data,
    words,
    write_spotlight,
)
from spotlight_queue import Queued, load_all, queue_root
from sections import ISSUE, Sections, add_sections, generated, read_blogs
from lake import (
    COMMITS,
    DIGEST_BLOG_POSTS,
    DIGEST_BROADCASTS,
    DIGEST_DRAFTS,
    DIGEST_ECOSYSTEM,
    DIGEST_FORUM,
    DIGEST_ISSUES,
    DIGEST_MODULAR,
    DIGEST_SECTIONS,
    DIGEST_SPOTLIGHTS,
    FORGE_PACKAGES,
    RELEASES,
    REPO_STATS,
    REPOS,
    add_str_or_null,
    add_ts_or_null,
    digest_broadcasts_schema,
    digest_drafts_schema,
    digest_ecosystem_schema,
    digest_ecosystem_spec,
    digest_forum_schema,
    digest_issues_schema,
    digest_modular_schema,
    digest_modular_spec,
    digest_sections_schema,
    digest_spotlights_schema,
)
from modularweek import read_week
from weekdigest import Fact


@fieldwise_init
struct ModularWeek(Copyable, Movable):
    """What `modular_week` hands `draft_issue` about a week."""

    var week: String
    """`2026-W49`."""
    var start: Int64
    """Its Monday at 00:00 UTC, in seconds since the epoch."""
    var facts: Int


def modular_week(mut ctx: Ctx, week: Week) raises -> ModularWeek:
    """Writes the week's facts to `digest.modular`, replacing the week's
    rows. A week still going is refused: its facts would be half a week's.
    """
    var name = String(week)
    var start = week_start(week)
    var end = start + 7 * 86400
    if now() < end:
        raise Error(name, " hasn't ended: it runs to ", end, " (epoch seconds)")
    var t = ensure_table(ctx, DIGEST_MODULAR, digest_modular_schema(), digest_modular_spec())
    var got = read_week(start, end)
    var by_kind = Dict[String, Int]()
    var b = BatchBuilder(digest_modular_schema())
    var c = b.roots.copy()
    for ref f in got.facts:
        var key = f.kind.copy() if f.kind != "commit" else String(f.product, " commits")
        by_kind[key] = by_kind.get(key, 0) + 1
        b.add_str(c[0], name)
        b.add_str(c[1], f.id)
        b.add_str(c[2], f.kind)
        b.add_str(c[3], f.product)
        add_str_or_null(b, c[4], f.area)
        add_ts_or_null(b, c[5], f.at)
        add_str_or_null(b, c[6], f.sha)
        b.add_str(c[7], f.title)
        add_str_or_null(b, c[8], f.body)
        add_str_or_null(b, c[9], f.change)
        if f.kind == "commit":
            b.add_int(c[10], f.files)
            b.add_bool(c[11], f.notes)
        else:
            b.add_null(c[10])
            b.add_null(c[11])
        add_str_or_null(b, c[12], f.url)
    var summary = String()
    for e in by_kind.items():
        summary += String(" ", e.key, "=", e.value)
    ctx.log(String(
        name, ": ", got.commits, " commits on main (", got.from_sha, "..",
        got.to_sha, "), ", len(got.facts), " facts:", summary,
    ))
    # `replaces=`: this append overwrites the week's partition.
    if b.rows() > 0:
        _ = append(ctx, t, [b^.build()])
    return ModularWeek(name, start, len(got.facts))


def _facts(mut ctx: Ctx, weeks: Seq[ModularWeek]) raises -> Dict[String, List[Fact]]:
    """The facts `digest.modular` has for `weeks`, by week, in the order
    they were written."""
    var out = Dict[String, List[Fact]]()
    for i in range(len(weeks)):
        out[weeks.items[i].week] = List[Fact]()
    var t = table(ctx, DIGEST_MODULAR)
    if not t.metadata.has_current_snapshot:
        return out^
    for b in scan(ctx, t).to_batches():
        var iw = col(b, "week")
        var iid = col(b, "fact_id")
        var ikind = col(b, "kind")
        var iproduct = col(b, "product")
        var iarea = col(b, "area")
        var iat = col(b, "at")
        var isha = col(b, "sha")
        var ititle = col(b, "title")
        var ibody = col(b, "body")
        var ichange = col(b, "change")
        var ifiles = col(b, "files")
        var inotes = col(b, "notes")
        var iurl = col(b, "url")
        for r in range(b.num_rows):
            var w = str_at(b.column(iw), r)
            if w not in out:
                continue
            out[w].append(Fact(
                str_at(b.column(iid), r), str_at(b.column(ikind), r),
                str_at(b.column(iproduct), r), str_at(b.column(iarea), r),
                i64_at(b.column(iat), r), str_at(b.column(isha), r),
                str_at(b.column(ititle), r), str_at(b.column(ibody), r),
                str_at(b.column(ichange), r), i64_at(b.column(ifiles), r),
                bool_at(b.column(inotes), r), str_at(b.column(iurl), r),
            ))
    return out^


def ecosystem_week(mut ctx: Ctx, w: ModularWeek) raises -> ModularWeek:
    """Writes the week's ecosystem facts (`ecosystem.week_facts`) to
    `digest.ecosystem`, replacing the week's rows, and hands the week on."""
    var t = ensure_table(ctx, DIGEST_ECOSYSTEM, digest_ecosystem_schema(), digest_ecosystem_spec())
    var facts = week_facts(w.start)
    var b = BatchBuilder(digest_ecosystem_schema())
    var c = b.roots.copy()
    var counts = Dict[String, Int]()
    for ref f in facts:
        counts[f.kind] = counts.get(f.kind, 0) + 1
        b.add_str(c[0], w.week)
        b.add_str(c[1], f.kind)
        b.add_int(c[2], Int64(f.rank))
        add_str_or_null(b, c[3], f.repo)
        b.add_int(c[4], f.value)
        b.add_int(c[5], f.total)
        add_str_or_null(b, c[6], f.text)
        add_str_or_null(b, c[7], f.detail)
        add_str_or_null(b, c[8], f.url)
    var summary = String()
    for e in counts.items():
        summary += String(" ", e.key, "=", e.value)
    ctx.log(String(w.week, ": ", len(facts), " ecosystem facts:", summary))
    if b.rows() > 0:
        _ = append(ctx, t, [b^.build()])
    return w.copy()


def _eco_facts(mut ctx: Ctx, weeks: Seq[ModularWeek]) raises -> Dict[String, List[EcoFact]]:
    """The facts `digest.ecosystem` has for `weeks`, by week."""
    var out = Dict[String, List[EcoFact]]()
    for i in range(len(weeks)):
        out[weeks.items[i].week] = List[EcoFact]()
    var t = table(ctx, DIGEST_ECOSYSTEM)
    if not t.metadata.has_current_snapshot:
        return out^
    for b in scan(ctx, t).to_batches():
        var iw = col(b, "week")
        var ikind = col(b, "kind")
        var irank = col(b, "rank")
        var irepo = col(b, "repo")
        var ivalue = col(b, "value")
        var itotal = col(b, "total")
        var itext = col(b, "text")
        var idetail = col(b, "detail")
        var iurl = col(b, "url")
        for r in range(b.num_rows):
            var w = str_at(b.column(iw), r)
            if w not in out:
                continue
            out[w].append(EcoFact(
                str_at(b.column(ikind), r), Int(i64_at(b.column(irank), r)),
                str_at(b.column(irepo), r), i64_at(b.column(ivalue), r),
                i64_at(b.column(itotal), r), str_at(b.column(itext), r),
                str_at(b.column(idetail), r), str_at(b.column(iurl), r),
            ))
    return out^


def _spotlights(mut ctx: Ctx) raises -> Dict[String, Tuple[Int64, String, String]]:
    """Each week's spotlight in `digest.spotlights`, its newest `ok` row:
    when it was written, the library and the section's Markdown."""
    var out = Dict[String, Tuple[Int64, String, String]]()
    var t = table(ctx, DIGEST_SPOTLIGHTS)
    if not t.metadata.has_current_snapshot:
        return out^
    for b in scan(ctx, t).to_batches():
        var iw = col(b, "week")
        var iat = col(b, "created_at")
        var istatus = col(b, "status")
        var irepo = col(b, "repo")
        var imd = col(b, "markdown")
        for r in range(b.num_rows):
            if str_at(b.column(istatus), r) != "ok":
                continue
            var w = str_at(b.column(iw), r)
            var at = i64_at(b.column(iat), r)
            if w in out and out[w][0] >= at:
                continue
            out[w] = (at, str_at(b.column(irepo), r), str_at(b.column(imd), r))
    return out^


def spotlight(mut ctx: Ctx, weeks: Seq[ModularWeek]) raises -> Seq[ModularWeek]:
    """Picks and writes each of the run's weeks' spotlight, oldest week
    first, into `digest.spotlights`: the editor's queued one with the
    highest priority (`spotlight_queue`) if any is left, else the best
    candidate, written by the model. A week that has one keeps it. Hands
    the weeks on."""
    var t = ensure_table(ctx, DIGEST_SPOTLIGHTS, digest_spotlights_schema())
    var have = _spotlights(ctx)
    var used = Dict[String, Bool]()
    for e in have.items():
        used[e.value[1].lower()] = True
    var queue = List[Queued]()
    var root = queue_root()
    try:
        queue = load_all(root)
        ctx.log(String(len(queue), " spotlights in the editor's queue (", root, ")"))
    except e:
        ctx.log(String("the editor's queue (", root, ") didn't read, so none is taken from it: ", e))
    var order = List[Int]()
    for i in range(len(weeks)):
        order.append(i)
    for i in range(1, len(order)):
        var j = i
        while j > 0 and weeks.items[order[j - 1]].week > weeks.items[order[j]].week:
            order.swap_elements(j - 1, j)
            j -= 1
    var b = BatchBuilder(digest_spotlights_schema())
    var c = b.roots.copy()
    for i in order:
        ref w = weeks.items[i]
        if w.week in have:
            ctx.log(String(w.week, ": keeps its spotlight, ", have[w.week][1]))
            continue
        var d = week_data(w.start)
        b.add_str(c[0], w.week)
        b.add_int(c[1], now() * 1_000_000)
        for ref q in queue:
            if q.priority > 0 and not d.current(q.repo):
                ctx.log(String(w.week, ": queued spotlight ", q.repo, " isn't a library in the census, skipped"))
        var k = pick_queued(queue, d, used)
        if k >= 0:
            var best = d.candidate(queue[k].repo).value().copy()
            var text = clean_text(queue[k].text)
            var by = queue[k].saved_by.copy()
            used[best.repo.lower()] = True
            ctx.log(String(
                w.week, ": spotlight on ", best.repo, " from the editor's queue (saved by ",
                by, "), ", words(text), " words",
            ))
            b.add_str(c[2], "ok")
            b.add_str(c[3], best.repo)
            b.add_int(c[4], best.score)
            b.add_int(c[5], Int64(best.week_commits))
            b.add_int(c[6], best.gained)
            b.add_int(c[7], best.stars)
            b.add_null(c[8])
            b.add_null(c[9])
            b.add_str(c[10], text)
            b.add_str(c[11], spotlight_markdown(d.libs[d.lib_at[best.repo]], now() * 1_000_000, text))
            b.add_null(c[12])
            b.add_int(c[13], 0)
            b.add_int(c[14], 0)
            b.add_str(c[15], String("editor:", by))
            continue
        var cands = candidates(d, used)
        if len(cands) == 0:
            ctx.log(String(w.week, ": no library qualifies for the spotlight"))
            b.add_str(c[2], "no candidate")
            for k in range(3, 15):
                b.add_null(c[k])
            b.add_str(c[15], "auto")
            continue
        ref best = cands[0]
        var others = String()
        for k in range(1, min(len(cands), 11)):
            others += String(cands[k].repo, " ", cands[k].score, "\n")
        var user = material(best, readme(best.repo))
        var got = write_spotlight(user)
        var md = String()
        if got.text:
            md = spotlight_markdown(d.libs[d.lib_at[best.repo]], now() * 1_000_000, got.text)
            used[best.repo.lower()] = True
            ctx.log(String(
                w.week, ": spotlight on ", best.repo, " (score ", best.score, ": ",
                best.week_commits, " commits, ", best.gained, " stars gained, of ",
                len(cands), " candidates), ", words(got.text), " words, ",
                got.input_tokens, " tokens in and ", got.output_tokens, " out",
            ))
        else:
            ctx.log(String(
                w.week, ": no spotlight text for ", best.repo, " after ", got.calls,
                " requests: ", got.error,
            ))
        b.add_str(c[2], "ok" if got.text else "no text")
        b.add_str(c[3], best.repo)
        b.add_int(c[4], best.score)
        b.add_int(c[5], Int64(best.week_commits))
        b.add_int(c[6], best.gained)
        b.add_int(c[7], best.stars)
        add_str_or_null(b, c[8], others)
        b.add_str(c[9], String("system:\n", SPOTLIGHT_SYSTEM, "\n\nuser:\n", user))
        add_str_or_null(b, c[10], got.raw)
        add_str_or_null(b, c[11], md)
        b.add_str(c[12], MODEL)
        b.add_int(c[13], got.input_tokens)
        b.add_int(c[14], got.output_tokens)
        b.add_str(c[15], "auto")
    if b.rows() > 0:
        _ = append(ctx, t, [b^.build()])
    return weeks.copy()


def _forums(mut ctx: Ctx) raises -> Dict[String, Tuple[Int64, String]]:
    """Each week's forum section in `digest.forum`, its newest `ok` row: when
    it was written and its Markdown."""
    var out = Dict[String, Tuple[Int64, String]]()
    var t = table(ctx, DIGEST_FORUM)
    if not t.metadata.has_current_snapshot:
        return out^
    for b in scan(ctx, t).to_batches():
        var iw = col(b, "week")
        var iat = col(b, "created_at")
        var istatus = col(b, "status")
        var imd = col(b, "markdown")
        for r in range(b.num_rows):
            if str_at(b.column(istatus), r) != "ok":
                continue
            var w = str_at(b.column(iw), r)
            var at = i64_at(b.column(iat), r)
            if w in out and out[w][0] >= at:
                continue
            out[w] = (at, str_at(b.column(imd), r))
    return out^


def forum_section(mut ctx: Ctx, weeks: Seq[ModularWeek]) raises -> Seq[ModularWeek]:
    """Writes each of the run's weeks' forum section (`forum.forum_week`) to
    `digest.forum`; a week that has one keeps it. Hands the weeks on."""
    var t = ensure_table(ctx, DIGEST_FORUM, digest_forum_schema())
    var have = _forums(ctx)
    var b = BatchBuilder(digest_forum_schema())
    var c = b.roots.copy()
    for i in range(len(weeks)):
        ref w = weeks.items[i]
        if w.week in have:
            ctx.log(String(w.week, ": keeps its forum section"))
            continue
        var f = forum_week(w.start, w.start + 7 * 86400)
        var status = String("ok")
        if f.error:
            status = f.error.copy()
            ctx.log(String(w.week, ": no forum section: ", f.error))
        elif not f.markdown:
            status = String("nothing to report")
        ctx.log(String(
            w.week, ": forum: ", f.posts, " posts in ", f.threads, " threads, ", f.lines,
            " in the section, ", f.input_tokens, " tokens in and ", f.output_tokens, " out in ",
            f.calls, " requests",
        ))
        b.add_str(c[0], w.week)
        b.add_int(c[1], now() * 1_000_000)
        b.add_str(c[2], status)
        b.add_int(c[3], Int64(f.posts))
        b.add_int(c[4], Int64(f.threads))
        b.add_int(c[5], Int64(f.lines))
        add_str_or_null(b, c[6], f.prompt)
        add_str_or_null(b, c[7], f.answer)
        add_str_or_null(b, c[8], f.markdown)
        b.add_str(c[9], MODEL)
        b.add_int(c[10], f.input_tokens)
        b.add_int(c[11], f.output_tokens)
    if b.rows() > 0:
        _ = append(ctx, t, [b^.build()])
    return weeks.copy()


def draft_issue(mut ctx: Ctx, weeks: Seq[ModularWeek]) raises -> Int:
    """Drafts each of the run's weeks from its rows in `digest.modular` and
    appends the drafts to `digest.drafts` as one snapshot; returns how many
    weeks got a draft."""
    var t = ensure_table(ctx, DIGEST_DRAFTS, digest_drafts_schema())
    var ti = ensure_table(ctx, DIGEST_ISSUES, digest_issues_schema())
    var ts = ensure_table(ctx, DIGEST_SECTIONS, digest_sections_schema())
    var facts = _facts(ctx, weeks)
    var eco = _eco_facts(ctx, weeks)
    var spots = _spotlights(ctx)
    var forums = _forums(ctx)
    var blogs = read_blogs(ctx)
    var bi = BatchBuilder(digest_issues_schema())
    var ci = bi.roots.copy()
    var bs = BatchBuilder(digest_sections_schema())
    var dir = getenv("WEEKLY_DRAFTS_DIR")
    var b = BatchBuilder(digest_drafts_schema())
    var c = b.roots.copy()
    var drafted = 0
    for i in range(len(weeks)):
        var w = weeks.items[i].copy()
        var created = now()
        var id = String(w.week, "-", created)
        ref fs = facts[w.week]
        var status = String("ok")
        var prompt = String()
        var raw = String()
        var markdown = String()
        var bullets = 0
        var dropped = 0
        var tokens_in = Int64(0)
        var tokens_out = Int64(0)
        var calls = 0
        if len(fs) == 0:
            status = String("no facts")
            ctx.log(String(w.week, ": no facts, nothing to draft"))
        else:
            var d = draft_week(w.week, w.start, fs)
            if not d.draft:
                raise Error(
                    w.week, ": no draft after ", d.calls, " requests: ", d.error,
                )
            ref draft = d.draft.value()
            markdown = render(w.week, w.start, id, draft, fs)
            var title = issue_title(w.start)
            var spot = spots[w.week][2] if w.week in spots else String()
            var blog_md = blogs.markdown(w.start)
            if blog_md:
                ctx.log(String(w.week, ": a Blogs section of ", blog_md.count("\n- "), " posts"))
            var text = default_text()
            var mine = load_text(queue_root(), w.week)
            if mine:
                text = mine.value().text.copy()
                ctx.log(String(w.week, ": around the editor's text, saved by ", mine.value().saved_by))
                for p in problems(text):
                    ctx.log(String(w.week, ": ", p))
            var sections = generated(draft, fs, eco[w.week], blog_md)
            sections["spotlight"] = spot
            var forum_md = forums[w.week][1] if w.week in forums else String()
            sections["forum"] = forum_md
            add_sections(bs, w.week, Sections(created * 1_000_000, ISSUE, sections.copy()))
            var body = fill(text, sections)
            bi.add_str(ci[0], w.week)
            bi.add_str(ci[1], id)
            bi.add_int(ci[2], created * 1_000_000)
            bi.add_str(ci[3], title)
            bi.add_str(ci[4], summary_of(body, draft.intro))
            bi.add_str(ci[5], body)
            bi.add_str(ci[6], markdown_html(body))
            bi.add_str(ci[7], MODEL)
            prompt = d.prompt.copy()
            raw = d.raw.copy()
            bullets = draft.bullets()
            dropped = draft.dropped
            tokens_in = d.input_tokens
            tokens_out = d.output_tokens
            calls = d.calls
            drafted += 1
            ctx.log(String(
                w.week, ": ", bullets, " bullets from ", len(fs), " facts (",
                dropped, " dropped), ", tokens_in, " tokens in and ", tokens_out,
                " out in ", calls, " requests, $", d.usd(),
            ))
            if dir:
                make_dirs(dir)
                var path = String(dir.rstrip("/"), "/", w.week, ".md")
                with open(path, "w") as f:
                    f.write(markdown)
                    f.write("\n")
                    if spot:
                        f.write(spot)
                        f.write("\n")
                    f.write(ecosystem_markdown(eco[w.week]))
                    if forum_md:
                        f.write("\n")
                        f.write(forum_md)
                    if blog_md:
                        f.write("\n")
                        f.write(blog_md)
                ctx.log(String(w.week, ": wrote ", path))
        b.add_str(c[0], w.week)
        b.add_str(c[1], id)
        b.add_int(c[2], created * 1_000_000)
        b.add_str(c[3], status)
        b.add_str(c[4], MODEL)
        b.add_str(c[5], prompt)
        add_str_or_null(b, c[6], raw)
        add_str_or_null(b, c[7], markdown)
        b.add_int(c[8], Int64(len(fs)))
        b.add_int(c[9], Int64(bullets))
        b.add_int(c[10], Int64(dropped))
        b.add_int(c[11], tokens_in)
        b.add_int(c[12], tokens_out)
        b.add_int(c[13], Int64(calls))
    if b.rows() > 0:
        _ = append(ctx, t, [b^.build()])
    # Before the issues, so an issue on the site has its sections.
    if bs.rows() > 0:
        _ = append(ctx, ts, [bs^.build()])
    if bi.rows() > 0:
        _ = append(ctx, ti, [bi^.build()])
    return drafted


def _url_part(s: String) -> String:
    """`s` percent-encoded for a query string (Kit's cursors are base64)."""
    comptime HEX = "0123456789ABCDEF"
    var out = String()
    for byte in s.as_bytes():
        var c = Int(byte)
        if (
            (c >= ord("A") and c <= ord("Z"))
            or (c >= ord("a") and c <= ord("z"))
            or (c >= ord("0") and c <= ord("9"))
            or c == ord("-")
            or c == ord("_")
            or c == ord(".")
            or c == ord("~")
        ):
            out += chr(c)
        else:
            out += String("%", HEX[byte = Int(c >> 4)], HEX[byte = Int(c & 0xF)])
    return out^


def _record(
    mut ctx: Ctx, week: String, issue_id: String, id: Int64, subject: String, how: String
) raises:
    """Appends the week's row to `digest.broadcasts`."""
    var t = ensure_table(ctx, DIGEST_BROADCASTS, digest_broadcasts_schema())
    var b = BatchBuilder(digest_broadcasts_schema())
    var c = b.roots.copy()
    b.add_str(c[0], week)
    b.add_str(c[1], issue_id)
    b.add_int(c[2], id)
    b.add_int(c[3], now() * 1_000_000)
    b.add_str(c[4], subject)
    b.add_str(c[5], how)
    _ = append(ctx, t, [b^.build()])


def kit_broadcast(mut ctx: Ctx, drafted: Int) raises -> Int:
    """Makes the newest issue of the run's week that ended in the last seven
    days a draft broadcast in Kit, unless that week has one; returns how
    many it made (0 or 1)."""
    var at = now()
    var week = String()
    for k in ctx.partitions.split(","):
        var start = week_start(Week.parse(k))
        if start + 7 * 86400 <= at and at < start + 14 * 86400:
            week = String(k)
    if not week:
        ctx.log(String(
            "no week of the run (", ctx.partitions, ") ended in the last 7 days: no broadcast"
        ))
        return 0
    if not getenv("KIT_API_KEY"):
        ctx.log(String(week, ": KIT_API_KEY is not set, no broadcast"))
        return 0
    var tb = ensure_table(ctx, DIGEST_BROADCASTS, digest_broadcasts_schema())
    if tb.metadata.has_current_snapshot:
        for b in scan(ctx, tb).to_batches():
            var iw = col(b, "week")
            var iid = col(b, "broadcast_id")
            for r in range(b.num_rows):
                if str_at(b.column(iw), r) == week:
                    ctx.log(String(
                        week, ": already has broadcast ", i64_at(b.column(iid), r),
                        " in Kit (digest.broadcasts), no other",
                    ))
                    return 0
    # The week's newest issue.
    var issue_id = String()
    var created = Int64(0)
    var subject = String()
    var summary = String()
    var html = String()
    var ti = table(ctx, DIGEST_ISSUES)
    if ti.metadata.has_current_snapshot:
        for b in scan(ctx, ti).to_batches():
            var iw = col(b, "week")
            var iid = col(b, "issue_id")
            var iat = col(b, "created_at")
            var ititle = col(b, "title")
            var isum = col(b, "summary")
            var ihtml = col(b, "html")
            for r in range(b.num_rows):
                var c = i64_at(b.column(iat), r)
                if str_at(b.column(iw), r) == week and c > created:
                    created = c
                    issue_id = str_at(b.column(iid), r)
                    subject = str_at(b.column(ititle), r)
                    summary = str_at(b.column(isum), r)
                    html = str_at(b.column(ihtml), r)
    if not issue_id:
        ctx.log(String(week, ": no issue in digest.issues, no broadcast"))
        return 0
    # Kit's own list, for a broadcast made by an attempt that failed before
    # recording it (a rerun reads digest.broadcasts as that attempt did).
    var cursor = String()
    for _ in range(100):
        var path = String("/broadcasts?per_page=500")
        if cursor:
            path += String("&after=", _url_part(cursor))
        var r = kit("GET", path)
        if r.status != 200:
            raise Error(week, ": listing broadcasts: ", kit_error(r.status, r.body))
        var page = find_subject(r.body, subject)
        if page.found > 0:
            ctx.log(String(
                week, ": Kit already has broadcast ", page.found, " (",
                page.status, ") titled \"", subject, "\", recorded it, no other",
            ))
            _record(ctx, week, issue_id, page.found, subject, "found")
            return 0
        if not page.next:
            break
        cursor = page.next.copy()
    var r = kit("POST", "/broadcasts", broadcast_body(week, issue_id, subject, summary, html))
    if r.status != 201 and r.status != 200:
        raise Error(week, ": creating the broadcast: ", kit_error(r.status, r.body))
    var id = broadcast_id(r.body)
    _record(ctx, week, issue_id, id, subject, "created")
    ctx.log(String(
        week, ": draft broadcast ", id, " in Kit from issue ", issue_id,
        " (\"", subject, "\"); review and send it from Kit",
    ))
    return 1

# `Mapped`: once per week of the run. `replaces=`: a rerun of a week
# rewrites its rows (the table is partitioned by `week`) rather than adding
# them again. The clone is made by the step itself, not a dista task: one
# repository, a few seconds of git.
comptime ModularWeekStep = Step[
    "modular_week",
    Week,
    ModularWeek,
    modular_week,
    Mapped,
    retries=1,
    replaces=[DIGEST_MODULAR],
]
# `Mapped` after `modular_week`: once per week, given that week's
# `ModularWeek`, which it hands on. It reads the census's tables the way the
# console does (`model.libraries`), so the issue agrees with the site.
comptime EcosystemWeekStep = Step[
    "ecosystem_week",
    ModularWeek,
    ModularWeek,
    ecosystem_week,
    Mapped,
    after=ModularWeekStep,
    retries=1,
    reads=[REPOS, COMMITS, REPO_STATS, RELEASES, FORGE_PACKAGES],
    replaces=[DIGEST_ECOSYSTEM],
]
# `Gather`: once per run, so the run's weeks take their spotlights in
# turn (two at once could pick the same library). `writes=`: every attempt
# is kept; a week's newest `ok` row is its spotlight. It reads the tables
# `ecosystem_week` does, for the same counts.
comptime SpotlightStep = Step[
    "spotlight",
    Seq[ModularWeek],
    Seq[ModularWeek],
    spotlight,
    Gather,
    after=EcosystemWeekStep,
    retries=1,
    reads=[REPOS, COMMITS, REPO_STATS, RELEASES, DIGEST_SPOTLIGHTS],
    writes=[DIGEST_SPOTLIGHTS],
]
# `Gather`: once per run, one week after another. `writes=`: every attempt
# is kept; a week's newest `ok` row is its section.
comptime ForumStep = Step[
    "forum",
    Seq[ModularWeek],
    Seq[ModularWeek],
    forum_section,
    Gather,
    after=SpotlightStep,
    retries=1,
    reads=[DIGEST_FORUM],
    writes=[DIGEST_FORUM],
]
# `Gather` after `Gather`: once per run, with every week's `ModularWeek`. It reads the
# facts back from the tables rather than taking them as the step's input,
# which morca keeps small. `writes=`, not `replaces=`: every draft and
# every issue is kept; the console serves each week's newest issue.
comptime DraftIssue = Step[
    "draft_issue",
    Seq[ModularWeek],
    Int,
    draft_issue,
    Gather,
    after=ForumStep,
    retries=1,
    reads=[DIGEST_MODULAR, DIGEST_ECOSYSTEM, DIGEST_SPOTLIGHTS, DIGEST_FORUM, DIGEST_BLOG_POSTS],
    writes=[DIGEST_DRAFTS, DIGEST_SECTIONS, DIGEST_ISSUES],
]
# `Gather` after `Gather`: once per run, after the issues are written; it
# finds its week in the run's partitions. `retries=0`: a request that may
# have made a broadcast isn't simply repeated (a rerun looks in Kit first).
comptime KitBroadcast = Step[
    "kit_broadcast",
    Int,
    Int,
    kit_broadcast,
    Gather,
    after=DraftIssue,
    retries=0,
    reads=[DIGEST_ISSUES, DIGEST_BROADCASTS],
    writes=[DIGEST_BROADCASTS],
]
# Mondays at 04:30 Pacific, for the week that ended on Sunday; the console
# looks at the tables every 30 minutes, so the issue is up by about 05:05
# (`fire=Previous`, the default, spelled out); `catchup=False` so a missed
# Monday doesn't pile up drafts.
comptime WeeklyDigest = Pipeline[
    "weekly_digest",
    ModularWeekStep,
    EcosystemWeekStep,
    SpotlightStep,
    ForumStep,
    DraftIssue,
    KitBroadcast,
    partitions=Weekly["2026-W46"],
    schedule=Cron["30 4 * * 1", "America/Los_Angeles"],
    fire=Previous,
    catchup=False,
]


def main() raises:
    if not getenv("MORCA_WAREHOUSE"):
        _ = setenv("MORCA_WAREHOUSE", "build/warehouse")
    morca_main[WeeklyDigest]()
