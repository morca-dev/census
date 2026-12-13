"""Writes each week's issue of This Week in Mojo, for an editor to review
before it is sent: a section on what changed in Mojo and MAX in
modular/modular, drafted by GLM 5.3 on Modular Cloud from the week's facts
(`digest.modular` to `digest.drafts`), and a section on the ecosystem the
census sees (new libraries, rising ones, releases, Mojo version moves),
counted from its tables with no model (`digest.ecosystem`). The assembled
issue goes to `digest.issues`, which the console serves at /weekly and in
/weekly/feed.xml; Kit reads that feed and makes each new issue a draft
broadcast, so nothing is sent until someone sends it from Kit. Weekly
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
libraries whose first Mojo commit is in the week, the ones that gained the most stars, the
releases published and the Mojo versions repositories moved to, incidental
Mojo repos left out, as the console counts them. A week's rows replace the
ones an earlier run wrote.

`draft_issue` runs once per run, over its weeks. For each it sends the
week's facts, with their ids, to GLM 5.3 on Modular Cloud (`draft`), which answers
with an intro and bullets for Mojo and for MAX as JSON, breaking changes
first and renames grouped, every bullet naming the fact ids it rests on. A bullet that names no fact of the week
is dropped, and the links in the Markdown are made from the ids. The
prompt, the model's answer and the Markdown are appended to
`digest.drafts`, so a week drafted again keeps its earlier drafts. Each draft is
also assembled with the week's ecosystem section into an issue, as
Markdown and HTML, appended to `digest.issues`. A week without facts gets
a row saying so, no file and no issue; a week whose two requests gave no
draft fails the step.
"""

from std.os import getenv, setenv

from dista import Seq
from morca import Cron, Ctx, Gather, Mapped, Pipeline, Previous, Step, Week, Weekly, morca_main
from morca.civil import days_from_civil, now
from morca.tables import BatchBuilder, append, ensure_table, scan, table

from cols import bool_at, col, i64_at, str_at
from command import make_dirs
from draft import MODEL, draft_week, render, render_body
from ecosystem import EcoFact, ecosystem_markdown, week_facts
from issue import issue_markdown, issue_title, markdown_html
from lake import (
    ACTIVITY,
    COMMITS,
    DIGEST_DRAFTS,
    DIGEST_ECOSYSTEM,
    DIGEST_ISSUES,
    DIGEST_MODULAR,
    MIGRATIONS,
    RELEASES,
    REPO_STATS,
    REPOS,
    add_str_or_null,
    add_ts_or_null,
    digest_drafts_schema,
    digest_ecosystem_schema,
    digest_ecosystem_spec,
    digest_issues_schema,
    digest_modular_schema,
    digest_modular_spec,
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


def week_start(week: Week) -> Int64:
    """The week's Monday at 00:00 UTC, in seconds since the epoch."""
    var d = week.monday()
    return days_from_civil(d.year, d.month, d.day) * 86400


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


def draft_issue(mut ctx: Ctx, weeks: Seq[ModularWeek]) raises -> Int:
    """Drafts each of the run's weeks from its rows in `digest.modular` and
    appends the drafts to `digest.drafts` as one snapshot; returns how many
    weeks got a draft."""
    var t = ensure_table(ctx, DIGEST_DRAFTS, digest_drafts_schema())
    var ti = ensure_table(ctx, DIGEST_ISSUES, digest_issues_schema())
    var facts = _facts(ctx, weeks)
    var eco = _eco_facts(ctx, weeks)
    var bi = BatchBuilder(digest_issues_schema())
    var ci = bi.roots.copy()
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
            var body = issue_markdown(render_body(draft, fs), ecosystem_markdown(eco[w.week]))
            bi.add_str(ci[0], w.week)
            bi.add_str(ci[1], id)
            bi.add_int(ci[2], created * 1_000_000)
            bi.add_str(ci[3], title)
            bi.add_str(ci[4], draft.intro)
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
                    f.write(ecosystem_markdown(eco[w.week]))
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
    if bi.rows() > 0:
        _ = append(ctx, ti, [bi^.build()])
    return drafted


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
    reads=[REPOS, COMMITS, REPO_STATS, ACTIVITY, RELEASES, MIGRATIONS],
    replaces=[DIGEST_ECOSYSTEM],
]
# `Gather`: once per run, with every week's `ModularWeek`. It reads the
# facts back from the tables rather than taking them as the step's input,
# which morca keeps small. `writes=`, not `replaces=`: every draft and
# every issue is kept; the console serves each week's newest issue.
comptime DraftIssue = Step[
    "draft_issue",
    Seq[ModularWeek],
    Int,
    draft_issue,
    Gather,
    after=EcosystemWeekStep,
    retries=1,
    reads=[DIGEST_MODULAR, DIGEST_ECOSYSTEM],
    writes=[DIGEST_DRAFTS, DIGEST_ISSUES],
]
# Mondays at 04:30 Pacific, for the week that ended on Sunday; the console
# looks at the tables every 30 minutes, so the issue is up by about 05:05
# (`fire=Previous`, the default, spelled out); `catchup=False` so a missed
# Monday doesn't pile up drafts.
comptime WeeklyDigest = Pipeline[
    "weekly_digest",
    ModularWeekStep,
    EcosystemWeekStep,
    DraftIssue,
    partitions=Weekly["2026-W46"],
    schedule=Cron["30 4 * * 1", "America/Los_Angeles"],
    fire=Previous,
    catchup=False,
]


def main() raises:
    if not getenv("MORCA_WAREHOUSE"):
        _ = setenv("MORCA_WAREHOUSE", "build/warehouse")
    morca_main[WeeklyDigest]()
