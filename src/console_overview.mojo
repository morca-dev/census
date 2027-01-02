"""The console's home page (`/`): the headline cards, the growth curves,
Rising, Most stars, Most active and Most depended on, then the repos per Mojo
version as donuts and per category. What changes comes first, for returning
readers."""

from flare.http import Request, Response, html_escape, internal_error, redirect
from morca.civil import now

from charts import compact, compact_bytes, donut, line_chart
from days import day_text
from forge import FORGE_URL, Forge, forge_url
from jscan import micros_to_iso
from listing import ListQuery, left_out, list_url, with_active, with_category, with_estimate, with_new, with_version
from categories import CATEGORIES_VERSION, VOTERS, category_keys, category_title
from model import Stored, stored_total
from overview import (
    ARCHIVE_START,
    RISING_FORK_WEIGHT,
    RISING_USED_BY_WEIGHT,
    Overview,
    archive_days_due,
    bucket_color,
    top_gains,
)

from console_cache import Cache, refresh_secs
from console_how import MORCA_UI
from console_layout import _empty, _gone_mark, _help, _n, _or_dash, _page, _this_month
from console_pages import page_json, page_line
from console_list import _raw_query, incidental_title
from console_weekly import weekly_teaser


def _signed(v: Int64) -> String:
    """`+1,234` or `-12`, in the colour of its direction."""
    if v > 0:
        return String("<span class=up>+", _n(v), "</span>")
    if v < 0:
        return String("<span class=down>&minus;", _n(-v), "</span>")
    return String("no change")


def _kpi(label: String, value: String, note: String, href: String = "", help: String = "") -> String:
    """One headline card; a link when `href` is given. `note` is HTML; `help`
    a `_help` after the label (not with `href`: no button inside a link)."""
    var inner = String("<b>", label, help, "</b><span>", value, "</span><small>", note, "</small>")
    if href.byte_length() > 0:
        return String("<a class=kpi href='", html_escape(href), "'>", inner, "</a>")
    return String("<div class=kpi>", inner, "</div>")


def _held(st: Stored, noun: String) -> String:
    """`1,234,567 events, 41 GB`."""
    return String(_n(st.records), " ", noun, ", ", compact_bytes(st.bytes))


def _input_kpi(c: Cache) -> String:
    """The Input processed card: what the lake holds now, records and bytes,
    from the tables' snapshot summaries (`model.read_stored`), with GH
    Archive's raw events, its index and the census tables apart in the
    help."""
    ref src = c.sources
    var all = stored_total(src.stored)
    var events = stored_total(src.stored, "gharchive.events")
    var index = Stored("", 0, 0)
    for name in ["gharchive.candidates", "gharchive.repo_hour", "gharchive.releases"]:
        var st = stored_total(src.stored, name)
        index.records += st.records
        index.bytes += st.bytes
    var census = stored_total(src.stored, "mojo.")
    var commits = stored_total(src.stored, "mojo.commits")
    var note = String("nothing loaded yet")
    if all.records > 0 or src.days > 0:
        note = String(
            compact(all.records), " records in ", len(src.stored), " table" if len(src.stored) == 1 else " tables",
            ", from ", _n(Int64(src.days)), " day" if src.days == 1 else " days", " of GH Archive and ",
            _n(Int64(c.all.ov.with_history)), " git history" if c.all.ov.with_history == 1 else " git histories",
        )
    var events_line = String(
        "not kept for any day loaded so far" if events.records == 0
        else String(_held(events, "events"), ", the ", _n(Int64(src.event_days)), " days loaded with them kept")
    )
    return _kpi(
        "Input processed", compact_bytes(all.bytes), note,
        help=_help(
            "h-kpi-input", "Input processed",
            String(
                "What the lake holds now: the rows of its tables and the size of their Parquet data files",
                " (zstd), by each table's current snapshot (Iceberg's <em>total-records</em> and",
                " <em>total-files-size</em>). GH Archive's raw events (gharchive.events): ", events_line,
                ". Its index, the candidates, repo-hours and releases of every day loaded",
                " (gharchive.candidates, repo_hour, releases): ", _held(index, "rows"),
                ". The census's tables (mojo.*), read from the repos' git histories and GitHub: ",
                _held(census, "rows"), ", of them ", _n(commits.records), " commits.",
                " Not recorded: the bytes downloaded from GH Archive (one .json.gz file an hour),",
                " and the events of the days whose raw events aren't kept.",
            ),
        ),
    )


def _forge_card(f: Forge, r: String) -> String:
    """The packages on mojo-forge per day over range `r`; "" before mojo_forge
    has run. The labels are days, or months when the range has over a year
    of them."""
    var n = len(f.days)
    if n == 0:
        return String()
    var months = range_months(r)
    var from_day = f.days[n - 1] - Int64(months * 365 // 12) if months > 0 else f.days[0]
    var start = 0
    while start < n - 1 and f.days[start] < from_day:
        start += 1
    var by_month = f.days[n - 1] - f.days[start] > 366
    var labels = List[String]()
    for k in range(start, n):
        var d = day_text(f.days[k])
        labels.append(String(d[byte=:7]) if by_month else String(d[byte=5:]))
    var names: List[String] = ["Packages"]
    var colors: List[String] = ["var(--ember)"]
    var series = List[List[Int64]]()
    series.append(_tail(f.counts, start, n - start))
    return _curve_card(
        "Packages on mojo-forge", labels, names, series, colors, False,
        String(
            "The packages on <a href='", FORGE_URL, "' rel=noopener>mojo-forge</a>, the community channel for",
            " Mojo packages on prefix.dev, counted once a day since ", day_text(f.counted_from), ".",
            " The days before are from when those packages were first uploaded, so any removed by then are missing."
            if f.days[0] < f.counted_from else "",
            " A repo that publishes some links to them from its page.",
        ),
        True,
        FORGE_URL,
    )


def _pct(part: Int, whole: Int) -> String:
    """`37%`, or `37.5%` below ten; `0%` for no whole."""
    if whole <= 0:
        return String("0%")
    var tenths = part * 1000 // whole
    if tenths >= 100 or tenths % 10 == 0:
        return String(tenths // 10, "%")
    return String(tenths // 10, ".", tenths % 10, "%")


def _repos_query(forge: Bool, sort: String = String("lines")) -> ListQuery:
    """The Repos page sorted by `sort`, in the scope of this page."""
    return ListQuery(sort, False, String(), False, String(), False, String(), forge=forge)


def _categories_card(c: Cache, forge: Bool = False) -> String:
    """Repos per category (`categories.categorize`), each linking to them;
    nothing before mojo_embed has run."""
    if c.embed_snapshot < 0 or len(c.categories) != len(c.libs):
        return String()
    var any = _repos_query(forge)
    var per = Dict[String, Int]()
    for i in range(len(c.categories)):
        ref k = c.categories[i]
        if k.byte_length() > 0 and not left_out(any, i, c.incidental, c.forged):
            per[k] = per.get(k, 0) + 1
    var total = 0
    for e in per.items():
        total += e.value
    if total == 0:
        return String()
    var h = String(
        "<h2>Repos by category",
        _help(
            "h-categories", "Repos by category",
            String(
                "Approximate. A repo with no description is Other; one whose description says"
                " bindings for or a port of a library goes by that; the rest go by the ", VOTERS,
                " nearest of 72 hand-labelled repos, by the embeddings of their descriptions"
                " (categories v", CATEGORIES_VERSION, "). About 4 in 5 agree with a hand label.",
            ),
        ),
        "</h2><div class=tbl><table><thead><tr><th>Category</th><th class=num>Repos</th>",
        "<th class=num>Share</th></tr></thead><tbody>",
    )
    for ref k in category_keys():
        var n = per.get(k, 0)
        if n == 0:
            continue
        h.write(
            "<tr><td><a href='", html_escape(list_url(with_category(any, k))), "'>",
            html_escape(category_title(k)), "</a></td><td class=num>", _n(Int64(n)),
            "</td><td class=num>", _pct(n, total), "</td></tr>",
        )
    h.write("</tbody></table></div>")
    return h^


def _family_url(f: String, active: Bool, estimate: Bool = False, forge: Bool = False) -> String:
    return list_url(with_version(with_active(with_estimate(_repos_query(forge), estimate), active), f))


def _family_donut(ov: Overview, active: Bool, estimate: Bool = False, forge: Bool = False) -> String:
    """A donut of the repos per Mojo version family (the ones active in the
    last year when `active`), each slice a link to the filtered Repos table,
    and a legend with the numbers."""
    var labels = List[String]()
    var values = List[Int]()
    var colors = List[String]()
    var hrefs = List[String]()
    var total = 0
    var names = ov.est_buckets.copy() if estimate else ov.buckets.copy()
    var counts = List[Int]()
    for n in range(len(names)):
        if estimate:
            counts.append(ov.est_bucket_active[n] if active else ov.est_bucket_repos[n])
        else:
            counts.append(ov.bucket_active[n] if active else ov.bucket_repos[n])
    for i in range(len(names)):
        var n = counts[i]
        total += n
        labels.append(names[i])
        values.append(n)
        colors.append(bucket_color(names[i]))
        hrefs.append(_family_url(names[i], active, estimate, forge))
    var what = String("active in the last year") if active else String("all")
    var svg = donut(
        labels, values, colors, hrefs, String(total), String("repos"),
        String("Donut chart: ", total, " repos (", what, ") by Mojo version"),
    )
    var legend = String("<ul class=legend>")
    for i in range(len(labels)):
        if values[i] == 0:
            continue
        legend.write(
            "<li><a href='", html_escape(hrefs[i]), "'><i class=sw style='background:", colors[i],
            "'></i>", html_escape(labels[i]),
            "<sup class=mark title='see the note under the charts'>*</sup>" if _no_version(labels[i]) else "",
            " <b>", values[i], "</b> <span class=mute>",
            _pct(values[i], total), "</span></a></li>",
        )
    legend.write("</ul>")
    return String(
        "<div class=card><h3>", "Active in the last year" if active else "All repos", "</h3>", svg, legend, "</div>"
    )


def _no_version(bucket: String) -> Bool:
    """The buckets of repos with no version, starred in the legends."""
    return bucket == "unknown" or bucket == "no-manifest"


def _count_of(names: List[String], counts: List[Int], name: String) -> Int:
    for i in range(len(names)):
        if names[i] == name:
            return counts[i]
    return 0


def _and(parts: List[String]) -> String:
    """`a`, `a and b`, `a, b and c`."""
    var out = String()
    for i in range(len(parts)):
        if i > 0:
            out += " and " if i == len(parts) - 1 else ", "
        out += parts[i]
    return out^


def versions_note(ov: Overview, estimate: Bool) -> String:
    """The footnote under the version donuts: what the starred `unknown` and
    `no-manifest` slices of all repos are made of, that the census is still
    reading the histories (while some aren't read), and the link to the
    estimate. Empty when every repo has a version."""
    ref names = ov.est_buckets if estimate else ov.buckets
    ref counts = ov.est_bucket_repos if estimate else ov.bucket_repos
    var unknown = _count_of(names, counts, "unknown")
    var none = _count_of(names, counts, "no-manifest")
    var unread = ov.est_unread if estimate else ov.unread
    var named_none = unknown - unread
    if unknown + none == 0:
        return String()
    # The first number names its noun: "540 repos don't ..., 36 have ...".
    var first = unread if unread > 0 else (named_none if named_none > 0 else none)
    var noun = String(" repo" if first == 1 else " repos")
    var unk = List[String]()
    if unread > 0:
        unk.append(
            String(_n(Int64(unread)), noun, " doesn't" if unread == 1 else " don't", " have their history read yet")
        )
        noun = String()
    if named_none > 0:
        unk.append(
            String(_n(Int64(named_none)), noun, " has" if named_none == 1 else " have", " a manifest that names no Mojo version")
        )
        noun = String()
    var parts = List[String]()
    if len(unk) > 0:
        parts.append(String(_and(unk), " (<em>unknown</em>)"))
    if none > 0:
        parts.append(
            String(
                _n(Int64(none)), noun, " states" if none == 1 else " state",
                " no version anywhere the census looks (<em>no-manifest</em>)",
            )
        )
    var h = String("<p class='mute note'>* ")
    if estimate:
        h += "With no estimate by date either, "
    if len(parts) == 2:
        h.write(parts[0], ", and ", parts[1], ".")
    else:
        h.write(parts[0], ".")
    if unread > 0:
        h.write(
            " The census is still reading them: ", _n(Int64(ov.with_history)), " of ",
            _n(Int64(ov.repos)), " histories read.",
        )
    if not estimate:
        var est_left = _count_of(ov.est_buckets, ov.est_bucket_repos, "unknown") + _count_of(
            ov.est_buckets, ov.est_bucket_repos, "no-manifest"
        )
        var filled = unknown + none - est_left
        if filled > 0:
            h.write(
                " <a href='/?estimate=1#versions'>Add the estimate by date</a> to fill in ",
                "all of them" if est_left == 0 else String(_n(Int64(filled)), " of them"), ".",
            )
    h += "</p>"
    return h^


def _legend(names: List[String], colors: List[String], values: List[String]) -> String:
    var h = String("<ul class=legend>")
    for i in range(len(names)):
        h.write(
            "<li><i style='background:", colors[i], "'></i>", html_escape(names[i]), " <b>",
            values[i], "</b></li>",
        )
    h.write("</ul>")
    return h^


def _curve_card(
    title: String,
    months: List[String],
    names: List[String],
    series: List[List[Int64]],
    colors: List[String],
    percent: Bool,
    note: String,
    area: Bool = False,
    href: String = String(),
) -> String:
    """A line chart in a card, `note` behind its "?". With `href`, the title
    links there and so does the rest of the card, but for the "?"."""
    var last = months[len(months) - 1]
    var aria = String("Line chart: ", title, ", ", months[0], " to ", last)
    var now_vals = List[String]()
    for ref s in series:
        now_vals.append(String(s[len(s) - 1], "%") if percent else _n(s[len(s) - 1]))
    var svg = line_chart(months, names, series, colors, percent, aria, area)
    # The class lets the chart's text be sized for small screens.
    svg = svg.replace("<svg viewBox", "<svg class=lc viewBox", )
    var id = String("h-", title.lower().replace(" ", "-"))
    var head = html_escape(title)
    if href.byte_length() > 0:
        head = String("<a href='", html_escape(href), "' rel=noopener>", head, " &#8599;</a>")
    return String(
        "<div class='card to'>" if href.byte_length() > 0 else "<div class=card>",
        "<h3>", head, _help(id, title, note), "</h3>", svg,
        _legend(names, colors, now_vals), "</div>",
    )


def _issues_card(ov: Overview, months: List[String], start: Int) -> String:
    """Issues opened and closed and pull requests opened and merged per
    month, over `months` (the commits card's, which end with the last full
    month), the first of them `ov.months[start]`; "" before mojo.issues
    has rows."""
    var n = len(months)
    if len(ov.issues_opened) < start + n or n < 2:
        return String()
    var total = Int64(0)
    for k in range(start, start + n):
        total += ov.issues_opened[k] + ov.prs_opened[k]
    if total == 0:
        return String()
    var names: List[String] = ["Issues opened", "Issues closed", "PRs opened", "PRs merged"]
    var colors: List[String] = ["var(--c1)", "var(--c2)", "var(--c3)", "var(--c4)"]
    var series = List[List[Int64]]()
    for src in [ov.issues_opened.copy(), ov.issues_closed.copy(), ov.prs_opened.copy(), ov.prs_merged.copy()]:
        series.append(_tail(src, start, n))
    return _curve_card(
        "Issues and PRs per month", months, names, series, colors, False,
        "From GitHub's issues list of each census repo (mojo.issues), to the last full month."
        " A repo counts once mojo_issues has read it.",
    )


comptime DEFAULT_RANGE = "12m"
"""The Growth charts' time range when `?range=` doesn't name one."""


def _ranges() -> List[String]:
    """The Growth charts' time ranges, `?range=`: the last 3 or 12 months, or
    every month."""
    return ["3m", "12m", "all"]


def growth_range(req: Request) -> String:
    """`?range=`, one of `_ranges()`; `DEFAULT_RANGE` when absent or unknown."""
    var r = String(req.query_param("range"))
    for ref k in _ranges():
        if r == k:
            return r^
    return String(DEFAULT_RANGE)


def range_months(r: String) -> Int:
    """How many months range `r` shows; 0 for all of them."""
    if r == "3m":
        return 3
    if r == "12m":
        return 12
    return 0


def range_start(n: Int, r: String) -> Int:
    """The first of `n` months that range `r` shows."""
    var k = range_months(r)
    return 0 if k == 0 or k >= n else n - k


def _tail(xs: List[Int64], start: Int, n: Int) -> List[Int64]:
    """`xs[start:start + n]`."""
    var out = List[Int64](capacity=n)
    for k in range(start, start + n):
        out.append(xs[k])
    return out^


def _months_from(m: List[String], start: Int) -> List[String]:
    var out = List[String](capacity=len(m) - start)
    for k in range(start, len(m)):
        out.append(m[k])
    return out^


def home_url(estimate: Bool, r: String, anchor: String = "", forge: Bool = False) -> String:
    """`/` with `?estimate=1`, `?range=` and `?forge=1` when not the defaults."""
    var q = String()
    if estimate:
        q += "estimate=1"
    if r != DEFAULT_RANGE:
        q.write("&" if q else "", "range=", r)
    if forge:
        q.write("&" if q else "", "forge=1")
    return String("/", "?" if q else "", q, anchor)


def _range_picker(estimate: Bool, r: String, forge: Bool = False) -> String:
    """The Growth charts' range links, the current one marked."""
    var labels: List[String] = ["Last 3 months", "Last 12 months", "All"]
    var h = String("<nav class=range aria-label='Time range of the growth charts'>")
    var keys = _ranges()
    for i in range(len(keys)):
        h.write(
            "<a href='", html_escape(home_url(estimate, keys[i], "#growth", forge)), "'",
            " aria-current=true" if keys[i] == r else "", ">", labels[i], "</a>",
        )
    h += "</nav>"
    return h^


def _as_of(ms: Int64) -> String:
    """`2026-11-05 03:12 UTC` for a time in milliseconds."""
    var iso = micros_to_iso(ms * 1000)
    return String(iso[byte=:10], " ", iso[byte=11:16], " UTC")


def _span(secs: Int) -> String:
    """`45 s`, `12 min`, `3 h 5 min`."""
    if secs < 90:
        return String(max(secs, 0), " s")
    var mins = (secs + 30) // 60
    if mins < 120:
        return String(mins, " min")
    return String(mins // 60, " h ", mins % 60, " min") if mins % 60 > 0 else String(mins // 60, " h")


comptime HISTORY_KEYS = MORCA_UI + "/pipelines/mojo_history"
"""mojo_history's keys on morca: which repos' histories are read."""
comptime ARCHIVE_COVERAGE = MORCA_UI + "/pipelines/gharchive?tab=operate&cov=year#coverage"
"""gharchive's coverage calendar on morca, by year: which days are loaded."""


def _incidental_note(n: Int) -> String:
    """The sentence that says how many incidental Mojo repos every number
    and table here leaves out; empty for none."""
    if n == 0:
        return String()
    return String(
        " The repo counts, curves and tables here leave out <a href='/repos?incidental=1' title='", incidental_title(), "'>",
        _n(Int64(n)), " incidental Mojo repo" if n == 1 else " incidental Mojo repos", "</a>.",
    )


def _title(coverage: String = String()) -> String:
    """The page's title, with what the census is and its `coverage` in the
    help beside it, so the charts start high on the page."""
    return String(
        "<h1>Mojourney: the Mojo ecosystem census",
        _help(
            "h-census", "the census",
            String(
                "How the Mojo language is being used on GitHub: the repos that contain Mojo, found in",
                " GH Archive, with their whole git history read. An independent project, not affiliated",
                " with Modular.", coverage,
            ),
        ),
        "</h1>",
    )


comptime PACKAGES_SHOWN = 15
"""How many packages the Forge page's Latest packages lists."""
comptime FORGE_DESCRIPTION = (
    "The packages on mojo-forge, the community channel for Mojo packages, and the public GitHub repos that publish them."
)


def _census_repo(c: Cache, repo: String) -> String:
    """The current name of the census repo called `repo` now or before, in
    any case; "" for one the census doesn't have."""
    var name = repo.lower()
    for ref l in c.libs:
        if l.repo.lower() == name:
            return l.repo
    return c.moved_to(repo)


def _latest_packages(c: Cache) -> String:
    """The `PACKAGES_SHOWN` packages of mojo-forge with the newest files."""
    var at = List[Int64]()
    for ref p in c.forge.latest:
        at.append(p.published_at)
    var order = top_gains(at, PACKAGES_SHOWN)
    if len(order) == 0:
        return String()
    var h = String(
        "<h2>Latest packages",
        _help(
            "h-packages", "Latest packages",
            "The packages with the newest files on mojo-forge, new ones and new versions alike, as of the census's daily read.",
        ),
        "</h2><div class=tbl><table><thead><tr><th>Package</th><th>Version</th><th>Published</th>",
        "<th>Repository</th><th>What it is</th></tr></thead><tbody>",
    )
    for i in order:
        ref p = c.forge.latest[i]
        var repo = _census_repo(c, p.repo)
        h.write(
            "<tr><td><a class=repo href='", html_escape(forge_url(p.package)), "' rel=noopener>",
            html_escape(p.package), "</a></td><td class=mono>", html_escape(p.version), "</td><td>",
            day_text(p.published_at // 86_400_000_000), "</td><td>",
        )
        if repo:
            h.write("<a href='/repos/", html_escape(repo), "'>", html_escape(repo), "</a>")
        else:
            h.write(_or_dash(p.repo))
        h.write("</td><td class=soft>", _or_dash(p.summary), "</td></tr>")
    h += "</tbody></table></div>"
    return h^


def _forge_top(c: Cache) -> String:
    """The Forge page's title and headline cards."""
    ref ov = c.on_forge.ov
    var new = 0
    var outside = 0
    for ref p in c.forge.latest:
        if p.first_published > Int64(c.built_day - 30) * 86_400_000_000:
            new += 1
        if not _census_repo(c, p.repo):
            outside += 1
    var total = len(c.forge.latest)
    var h = String(
        "<h1>Mojo Forge",
        _help(
            "h-forge", "this page",
            String(
                "The home page over the repos that publish a package on <a href='", FORGE_URL,
                "' rel=noopener>mojo-forge</a>, the community channel for Mojo packages. A package belongs to the",
                " GitHub repo its latest file's attestation names. The numbers count those repos' whole",
                " history, from before they published too.",
            ),
        ),
        "</h1><div class=kpis>",
        _kpi(
            "Packages", String("<a href='", FORGE_URL, "' rel=noopener>", _n(Int64(total)), "</a>"),
            String(_signed(Int64(new)), " in 30 days"),
        ),
        _kpi(
            "Repos", String("<a href='", html_escape(list_url(_repos_query(True))), "'>", _n(Int64(ov.repos)), "</a>"),
            String(
                "publish ", _n(Int64(total - outside)), " of the packages",
            ) if outside > 0 else String("publish them all"),
            help=_help(
                "h-kpi-forge-repos", "Repos",
                String(
                    _n(Int64(outside)), " package" if outside == 1 else " packages", " of the ", _n(Int64(total)),
                    " come from a repo the census has not found, or name none, and only count under Packages.",
                ),
            ) if outside > 0 else String(),
        ),
        _kpi("Commits", _n(Int64(ov.commits)), String("in their whole history")),
        _kpi("Lines of Mojo", compact(ov.lines), String(_signed(ov.lines - ov.lines_30_ago), " in 30 days")),
        _kpi(
            "Active repos",
            String(
                "<a href='", html_escape(list_url(with_active(_repos_query(True), True))), "'>", _n(Int64(ov.active)), "</a>",
            ),
            String("a commit in the last year: ", _pct(ov.active, ov.with_history)),
        ),
        _kpi(
            "Commits, 30 days", _n(Int64(ov.commits_30)),
            String(_signed(Int64(ov.commits_30 - ov.commits_prev_30)), " vs the 30 days before"),
        ),
        "</div>",
    )
    return h^


def overview(req: Request, c: Cache) raises -> Response:
    if _raw_query(req).byte_length() > 0 and (
        req.query_param("sort").byte_length() > 0
        or req.query_param("dir").byte_length() > 0
        or req.query_param("version").byte_length() > 0
        or req.query_param("active").byte_length() > 0
        or req.query_param("new").byte_length() > 0
    ):
        # The Repos table used to be the home page: keep its links working.
        return redirect(String("/repos?", _raw_query(req)), 301)
    try:
        var forge = req.query_param("forge") == "1"
        # What the page counts: every repo, or the ones on mojo-forge.
        ref v = c.on_forge if forge else c.all
        ref ov = v.ov
        var estimate = req.query_param("estimate") == "1"
        var rng = growth_range(req)
        var other = home_url(estimate, rng, forge=not forge)
        if forge and ov.repos == 0:
            return _page(
                "Mojo Forge", String("<h1>Mojo Forge</h1>", _empty(
                    "No packages yet", "The census has not read mojo-forge's packages, or knows none of their repos.",
                )), "overview", forge=True, other=other,
            )
        if ov.repos == 0:
            var h = String(_title(), weekly_teaser(c.weekly))
            h.write(
                _empty(
                    "No repos yet",
                    "The lake is still filling. The pipelines read GH Archive an hour at a"
                    " time, so this page fills in as they catch up.",
                )
            )
            h.write("<div class=kpis>", _input_kpi(c), "</div>")
            return _page("", h^, "overview", description=page_line("/"), alternate=page_json("/"))
        var dc = ov.commits_30 - ov.commits_prev_30
        # Coverage: the repos whose history is read, and the GH Archive days
        # loaded since ARCHIVE_START; most numbers below rest on one of them.
        var due = archive_days_due(c.built_day)
        var got = min(c.sources.archive_days, due)
        var hist_of = String(_n(Int64(ov.with_history)), " of ", _n(Int64(ov.repos)), " repos")
        var hist_pct = _pct(ov.with_history, ov.repos)
        var days_of = String(_n(Int64(got)), " of ", _n(Int64(due)), " days")
        var days_pct = _pct(got, due)
        var hist_a = String("<a href='", html_escape(HISTORY_KEYS), "' rel=noopener>")
        var days_a = String("<a href='", html_escape(ARCHIVE_COVERAGE), "' rel=noopener>")
        var hist_help = String(
            "Partial coverage: counted over the ", _n(Int64(ov.with_history)),
            " repos whose git history is read, ", hist_pct, " of the ", _n(Int64(ov.repos)),
            " found so far. ", hist_a, "mojo_history's keys</a> show which are read.",
        )
        var coverage = String(
            "<br><br><b>Coverage:</b> git histories read for ", hist_a, hist_of, "</a> (", hist_pct,
            "); GH Archive loaded for ", days_a, days_of, "</a> since ", day_text(Int64(ARCHIVE_START)),
            " (", days_pct, "). Numbers that rest on either are partial and grow as the pipelines catch up.",
            _incidental_note(ov.incidental),
        )
        var h = String()
        if forge:
            h.write(_forge_top(c))
        else:
            h.write(_title(coverage), weekly_teaser(c.weekly))
            h.write(
                "<div class=kpis>",
                _kpi(
                    "Repos", String("<a href='/repos'>", _n(Int64(ov.repos)), "</a>"),
                    String(
                        "<a href='", html_escape(list_url(with_new(ListQuery(String("lines"), False, String(), False, String(), False, String()), String("30d")))), "'>",
                        _signed(Int64(ov.with_history - ov.repos_30_ago)), " in 30 days</a> of the ",
                        _n(Int64(ov.with_history)), " with history",
                    ),
                    help=_help(
                        "h-kpi-repos", "Repos",
                        String(
                            "Partial coverage: repos are found in the GH Archive days loaded so far, ", days_of,
                            " (", days_pct, "), so the total is a lower bound (", days_a, "coverage calendar</a>).",
                            " The change in 30 days is by first Mojo commit, so it counts only the ",
                            _n(Int64(ov.with_history)), " repos whose git history is read (", hist_pct, "; ",
                            hist_a, "mojo_history's keys</a>).",
                        ),
                    ),
                ),
                _kpi(
                    "Commits", _n(Int64(ov.commits)),
                    String("in the ", _n(Int64(ov.with_history)), " repos whose history is read"),
                    help=_help("h-kpi-commits", "Commits", hist_help),
                ),
                _kpi(
                    "Lines of Mojo",
                    String(
                        "<a href='", html_escape(list_url(ListQuery(String("lines"), False, String(), False, String(), False, String()))),
                        "'>", compact(ov.lines), "</a>",
                    ),
                    String(_signed(ov.lines - ov.lines_30_ago), " in 30 days"),
                    help=_help("h-kpi-lines", "Lines of Mojo", hist_help),
                ),
                _kpi(
                    "Active repos", String("<a href='/repos?active=1y'>", _n(Int64(ov.active)), "</a>"),
                    String(
                        "a commit in the last year: ", _pct(ov.active, ov.with_history), " of the ",
                        _n(Int64(ov.with_history)), " repos whose history is read",
                    ),
                    help=_help("h-kpi-active", "Active repos", hist_help),
                ),
                _kpi(
                    "Commits, 30 days", _n(Int64(ov.commits_30)),
                    String(_signed(Int64(dc)), " vs the 30 days before"),
                    help=_help("h-kpi-commits30", "Commits, 30 days", hist_help),
                ),
                _kpi(
                    "New repos this month",
                    String("<a href='/repos?new=month'>", _n(Int64(ov.new_this_month)), "</a>"),
                    String(
                        "<a href='/repos?new=last-month'>", ov.new_last_month,
                        " last month</a> (first Mojo commit)",
                    ),
                    help=_help("h-kpi-new", "New repos this month", hist_help),
                ),
                _input_kpi(c),
                "</div>",
            )
        # Growth.
        if len(ov.months) >= 2:
            # The months `rng` shows: the last 3 or 12, or all.
            var start = range_start(len(ov.months), rng)
            var m = _months_from(ov.months, start)
            var single_color: List[String] = ["var(--ember)"]
            var lines_names: List[String] = ["Lines of Mojo"]
            var lines_series = List[List[Int64]]()
            lines_series.append(_tail(ov.lines_series, start, len(m)))
            var repos_names: List[String] = ["Repos"]
            var repos_series = List[List[Int64]]()
            repos_series.append(_tail(ov.repos_series, start, len(m)))
            # Commits per month ends with the last full month, and shows as
            # many months as the others.
            var full = len(ov.months)
            if full > 2 and ov.months[full - 1] == _this_month():
                full -= 1
            var cstart = range_start(full, rng)
            var cm = List[String]()
            for k in range(cstart, full):
                cm.append(ov.months[k])
            var commits_names: List[String] = ["Commits"]
            var commits_series = List[List[Int64]]()
            commits_series.append(_tail(ov.commits_series, cstart, len(cm)))
            var issues_card = _issues_card(ov, cm, cstart)
            h.write(
                "<h2 id=growth>Growth",
                _help(
                    "h-growth", "Growth",
                    "Monthly, from each repo's full git history, so the curves reach back before"
                    " the census found the repos. Pick the last 3 or 12 months, or all of them.",
                ),
                "</h2>", _range_picker(estimate, rng, forge), "<div class=cols>",
                _forge_card(c.forge, rng),
                _curve_card(
                    "Lines of Mojo", m, lines_names, lines_series, single_color, False,
                    "Lines of Mojo at the end of each month, summed over every repo.", True,
                ),
                _curve_card(
                    "Repos", m, repos_names, repos_series, single_color, False,
                    "A repo counts from its first Mojo commit.", True,
                ),
                _curve_card(
                    "Commits per month", cm, commits_names, commits_series, single_color, False,
                    "Commits in the repos' first-parent histories, to the last full month.", True,
                ),
                issues_card,
            )
            # Tooling share, in percent of the repos that exist that month.
            var none = List[Int64]()
            var magic = List[Int64]()
            var pixi = List[Int64]()
            var bazel = List[Int64]()
            var python = List[Int64]()
            for k in range(start, len(ov.months)):
                var tot = (
                    ov.tool_none[k] + ov.tool_magic[k] + ov.tool_pixi[k]
                    + ov.tool_bazel[k] + ov.tool_python[k]
                )
                var t = tot if tot > 0 else Int64(1)
                none.append(ov.tool_none[k] * 100 // t)
                magic.append(ov.tool_magic[k] * 100 // t)
                pixi.append(ov.tool_pixi[k] * 100 // t)
                bazel.append(ov.tool_bazel[k] * 100 // t)
                python.append(ov.tool_python[k] * 100 // t)
            var tool_names: List[String] = ["none", "magic", "pixi", "bazel", "python"]
            var tool_colors: List[String] = ["var(--c5)", "var(--c1)", "var(--c2)", "var(--c3)", "var(--c4)"]
            var tool_series = List[List[Int64]]()
            tool_series.append(none^)
            tool_series.append(magic^)
            tool_series.append(pixi^)
            tool_series.append(bazel^)
            tool_series.append(python^)
            h.write(
                _curve_card(
                    "Tooling", m, tool_names, tool_series, tool_colors, True,
                    String(
                        "Share of repos by how they manage Mojo: no lock file or manifest, magic, pixi,",
                        " bazel, or python (Mojo from PyPI with uv, poetry, pdm or pip).",
                    ),
                ),
                "</div>",
            )
        if forge:
            h.write(_latest_packages(c))
        # Rising and the most active repos, side by side.
        h.write("<div class=cols><div>")
        h.write(
            "<h2>Rising",
            _help(
                "h-rising", "Rising",
                String(
                    "The repos with the highest score over the last 30 days: the stars and forks they",
                    " gained (GH Archive's WatchEvents and ForkEvents on the days loaded so far) and the",
                    " census repos that depend on them. Score = stars gained + ", RISING_FORK_WEIGHT,
                    " &times; forks gained + ", RISING_USED_BY_WEIGHT, " &times; repos using it now; a",
                    " repo needs a new star or fork to be ranked. Stars is its total now.",
                    " Partial coverage: GH Archive is loaded for ", days_of, " since ",
                    day_text(Int64(ARCHIVE_START)), " (", days_pct, "), and a day not loaded adds no",
                    " stars or forks (", days_a, "coverage calendar</a>).",
                ),
            ),
            "</h2>",
        )
        if len(v.rising) > 0:
            h.write(
                "<div class=tbl><table><thead><tr>",
                "<th>Repository</th><th class=num>Stars, 30 days</th><th class=num>Stars</th>",
                "<th class=num>Forks, 30 days</th>",
                "<th class=num>Used by</th><th class=num>Score</th></tr></thead><tbody>",
            )
            for i in range(len(v.rising)):
                h.write(
                    "<tr><td><a class=repo href='/repos/", html_escape(v.rising[i]), "'>",
                    html_escape(v.rising[i]), "</a>", _gone_mark(c.state_of(v.rising[i])), "</td><td class=num>", _signed(v.rising_gain[i]),
                    "</td><td class=num>", _n(v.rising_stars[i]),
                    "</td><td class=num>", _signed(v.rising_forks[i]),
                    "</td><td class=num>", _n(v.rising_used_by[i]),
                    "</td><td class=num>", _n(v.rising_score[i]), "</td></tr>",
                )
            h.write("</tbody></table></div>")
        h.write(
            "<h2><a href='",
            html_escape(list_url(_repos_query(forge, "stars"))),
            "'>Most stars</a>",
            _help(
                "h-stars", "Most stars",
                "The repos with the most GitHub stars now, and the stars they gained in the last 30 days.",
            ),
            "</h2>",
        )
        if len(v.starred) > 0:
            h.write(
                "<div class=tbl><table><thead><tr>",
                "<th>Repository</th><th class=num>Stars</th><th class=num>Stars, 30 days</th>",
                "<th class=num>Forks</th><th class=num>Used by</th></tr></thead><tbody>",
            )
            for i in range(len(v.starred)):
                h.write(
                    "<tr><td><a class=repo href='/repos/", html_escape(v.starred[i]), "'>",
                    html_escape(v.starred[i]), "</a>", _gone_mark(c.state_of(v.starred[i])), "</td><td class=num>", _n(v.starred_stars[i]),
                    "</td><td class=num>", _signed(v.starred_gain[i]),
                    "</td><td class=num>", _n(v.starred_forks[i]),
                    "</td><td class=num>", _n(v.starred_used_by[i]), "</td></tr>",
                )
            h.write("</tbody></table></div>")
        h.write(
            "</div><div><h2><a href='",
            html_escape(list_url(_repos_query(forge, "commits30"))),
            "'>Most active</a>",
            _help(
                "h-active", "Most active",
                "The repos with the most commits in the last 30 days, and how many lines of Mojo"
                " they grew by.",
            ),
            "</h2>",
        )
        if len(v.active_repos) > 0:
            h.write(
                "<div class=tbl><table><thead><tr><th>Repository</th><th class=num>Commits, 30 days</th>",
                "<th class=num>Lines, 30 days</th></tr></thead><tbody>",
            )
            for i in range(len(v.active_repos)):
                h.write(
                    "<tr><td><a class=repo href='/repos/", html_escape(v.active_repos[i]), "'>",
                    html_escape(v.active_repos[i]), "</a>", _gone_mark(c.state_of(v.active_repos[i])), "</td><td class=num>", _n(v.active_commits[i]),
                    "</td><td class=num>", _signed(v.active_lines[i]), "</td></tr>",
                )
            h.write("</tbody></table></div>")
        h.write("</div></div>")
        # The libraries the most census repos declare a dependency on.
        if len(v.depended) > 0:
            h.write(
                "<div class=cols><div><h2><a href='",
                html_escape(list_url(_repos_query(forge, "used_by"))),
                "'>Most depended on</a>",
                _help(
                    "h-depended", "Most depended on",
                    "The repos the most census repos declare a dependency on, in the manifests at"
                    " their HEAD (pixi, magic, pyproject, recipe): by GitHub URL, package name or"
                    " repo name. A dependency is internal when both repos have the same GitHub"
                    " owner; Outside the org counts the rest. When two or more of one owner's repos"
                    " would be listed they are one row, owner/*: Used by counts the distinct repos"
                    " that depend on any of them, and Stars and Forks are their sums.",
                ),
                "</h2>",
                "<div class=tbl><table><thead><tr><th>Repository</th><th class=num>Used by</th>",
                "<th class=num>Outside the org</th>",
                "<th class=num>Stars</th><th class=num>Forks</th></tr></thead><tbody>",
            )
            for ref d in v.depended:
                if d.group:
                    h.write(
                        "<tr><td><a class=repo href='/search?q=", html_escape(d.owner), "&amp;forge=1" if forge else "", "'>",
                        html_escape(d.name), "</a> <span class=mute>&middot; ", len(d.members),
                        " repos</span>",
                    )
                else:
                    h.write(
                        "<tr><td><a class=repo href='/repos/", html_escape(d.name), "'>",
                        html_escape(d.name), "</a>", _gone_mark(c.state_of(d.name)),
                    )
                h.write(
                    "</td><td class=num>", _n(d.used_by), "</td><td class=num>", _n(d.used_by - d.internal),
                    "</td><td class=num>", _n(d.stars), "</td><td class=num>", _n(d.forks), "</td></tr>",
                )
            h.write("</tbody></table></div></div></div>")
        # Repos per Mojo version family.
        h.write(
            "<h2 id=versions>Repos by Mojo version",
            _help(
                "h-versions", "Repos by Mojo version",
                "The version a repo states: its latest lock file or manifest, else its CI, Docker or"
                " README files. <em>no-manifest</em> is a repo with nothing there to read (mostly"
                " early projects from before magic and pixi); <em>unknown</em> has a manifest that"
                " names no Mojo version, or its history isn't read yet. The note under the charts"
                " (<em>*</em>) counts each. Click a slice for its repos.",
            ),
            "</h2><p class=sub>Counting <strong>", "detected and estimated versions" if estimate else "detected versions only",
            "</strong>. <a href='", html_escape(home_url(not estimate, rng, "#versions", forge)), "'>",
            "Show detected only" if estimate else "Add an estimate by date for repos with no version",
            "</a>",
            _help(
                "h-estimate", "the estimate by date",
                "The estimate is the Mojo release current at the repo's last Mojo commit: a guess,"
                " not a detection. It fills in only repos with no detected version.",
            ),
            "</p>",
            "<div class=cols>", _family_donut(ov, False, estimate, forge), _family_donut(ov, True, estimate, forge), "</div>",
            versions_note(ov, estimate),
            _categories_card(c, forge),
        )
        # As of.
        h.write(
            "<p class=asof>Data as of ", _as_of(c.sources.as_of_ms), ". Refreshed every ",
            _span(refresh_secs()), "; built ", _span(Int(now() - c.built_at)), " ago.",
        )
        if c.sources.days > 0:
            h.write(
                " GH Archive days loaded: ", c.sources.days, ", ", c.sources.first_day, " to ",
                c.sources.last_day, ".",
            )
        h.write(
            _help(
                "h-asof", "the data",
                String(
                    "As of the latest snapshot of the tables behind this page; every run is on <a href='",
                    MORCA_UI, "/runs' rel=noopener>orca.mojourney.dev/runs</a>. Repos are discovered",
                    " from the GH Archive days loaded so far: a repo is found only when an event of it",
                    " falls on a loaded day, so the repo count is a lower bound.",
                ),
            ),
            "</p>",
        )
        if forge:
            return _page(
                "Mojo Forge", h^, "overview", description=FORGE_DESCRIPTION, alternate="/api/overview?forge=1",
                forge=True, other=other,
            )
        return _page("", h^, "overview", description=page_line("/"), alternate=page_json("/"), other=other)
    except e:
        return internal_error(String(e))
