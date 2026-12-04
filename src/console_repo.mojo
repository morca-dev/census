"""The console's page of one repo (`/repos/<owner>/<name>`): its title block,
lines of Mojo, commits and issues over time (as tabs, `?chart=`), dependencies, similar repos, stars per month,
contributors per month, releases and tags, issues and pull requests, migrations and latest commits."""

from flare.http import Request, Response, html_escape, internal_error, not_found, redirect
from ci import CiRow, ci_at
from contributors import RepoContributors
from days import day_text
from deps import other_owners
from incidental import incidental_why, is_incidental
from model import Library, MonthActivity, Point, day
from similar import Neighbor
from categories import CATEGORIES_VERSION, VOTERS, category_title
from committype import commit_type_keys, commit_type_title, has_subjects, typed_commits
from overview import DAY_US, month_label, month_of_days, tool_code, unversioned
from versions import source_label, usable

from console_badge import badges_section
from console_cache import Cache, RepoData
from issues import IssueRow, RepoIssues
from console_how import MORCA_UI
from console_layout import _age, _chips, _empty, _help, _n, _now_days, _or_dash, _page, _this_month
from console_migrations_body import _line_chart


comptime COMMITS_SHOWN = 50
"""How many of a repository's commits the page lists; the JSON has all."""


def _chart(points: List[Point]) -> String:
    """Lines of Mojo over time, as an SVG polyline with the area under it."""
    if len(points) < 2:
        return String(
            "<div class=card><p class=mute>Too few commits read to draw a line.</p></div>"
        )
    var w = 900
    var h = 180
    var t0 = points[0].at
    var t1 = points[len(points) - 1].at
    var top = Int64(1)
    for ref p in points:
        if p.lines > top:
            top = p.lines
    var span = max(t1 - t0, Int64(1))
    var pts = String()
    for ref p in points:
        var x = Int((p.at - t0) * Int64(w) // span)
        var y = h - Int(max(p.lines, Int64(0)) * Int64(h - 10) // top)
        pts.write(x, ",", y, " ")
    return String(
        "<div class=card><svg viewBox='-4 -4 ", w + 8, " ", h + 8,
        "' role=img aria-label='lines of Mojo over time'>",
        "<polygon fill='var(--ember)' fill-opacity='.12' points='0,", h, " ", pts, w, ",", h, "'/>",
        "<polyline fill=none stroke='var(--ember)' stroke-width=2 stroke-linejoin=round points='", pts, "'/></svg>",
        "<p class=mute>", day(t0), " to ", day(t1), "; peak ", _n(top), " lines</p></div>",
    )


@fieldwise_init
struct Months(Copyable, Movable):
    """A run of months, `first` to `last` (months since 1970-01); `last` is
    -1 when there is none."""

    var first: Int
    var last: Int

    def count(self) -> Int:
        return max(self.last - self.first + 1, 0)


def _month_of(at: Int64) -> Int:
    """Months since 1970-01 of `at` (microseconds since the epoch)."""
    return month_of_days(Int(at // DAY_US))


def month_span(series: List[List[Int64]]) -> Months:
    """The months from the earliest to the latest time in `series`
    (microseconds; 0 for none, left out)."""
    var first = -1
    var last = -1
    for ref s in series:
        for t in s:
            if t <= 0:
                continue
            var m = _month_of(t)
            if first < 0 or m < first:
                first = m
            last = max(last, m)
    if last < 0:
        return Months(0, -1)
    return Months(first, last)


def month_counts(times: List[Int64], span: Months) -> List[Int]:
    """How many of `times` fall in each month of `span`."""
    var out = List[Int](length=span.count(), fill=0)
    for t in times:
        if t <= 0:
            continue
        var k = _month_of(t) - span.first
        if k >= 0 and k < len(out):
            out[k] += 1
    return out^


def commit_times(pts: List[Point]) -> List[Int64]:
    var out = List[Int64]()
    for ref p in pts:
        out.append(p.at)
    return out^


def _cum_chart(
    series: List[List[Int64]],
    names: List[String],
    colors: List[String],
    aria: String,
    note: String,
) -> String:
    """Each of `series` (times in microseconds) counted up over time, one
    line each, the first with the area under it, in the style of `_chart`;
    `note` (HTML) follows the date range."""
    var sorted = List[List[Int64]]()
    var t0 = Int64(0)
    var t1 = Int64(0)
    var top = 1
    var seen = False
    for ref s in series:
        var x = List[Int64]()
        for t in s:
            if t > 0:
                x.append(t)
        sort(x)
        if len(x) > 0:
            if not seen or x[0] < t0:
                t0 = x[0]
            if not seen or x[len(x) - 1] > t1:
                t1 = x[len(x) - 1]
            seen = True
        top = max(top, len(x))
        sorted.append(x^)
    var w = 900
    var h = 180
    var span = max(t1 - t0, Int64(1))
    var svg = String(
        "<div class=card><svg viewBox='-4 -4 ", w + 8, " ", h + 8, "' role=img aria-label='",
        html_escape(aria), "'>",
    )
    var legend = String("<ul class=legend>")
    for si in range(len(sorted)):
        ref x = sorted[si]
        var color = colors[si] if si < len(colors) else String("var(--c", si % 6, ")")
        var n = len(x)
        var pts = String()
        var first_x = 0
        var y = h
        for i in range(n):
            var px = Int((x[i] - t0) * Int64(w) // span)
            if i == 0:
                first_x = px
                pts.write(px, ",", h, " ")
            # One point per pixel column: the count at its last time.
            if i + 1 < n and Int((x[i + 1] - t0) * Int64(w) // span) == px:
                continue
            y = h - (i + 1) * (h - 10) // top
            pts.write(px, ",", y, " ")
        if n > 0:
            pts.write(w, ",", y)
            if si == 0:
                svg.write(
                    "<polygon fill='", color, "' fill-opacity='.12' points='", first_x, ",", h, " ", pts,
                    " ", w, ",", h, "'/>",
                )
            svg.write(
                "<polyline fill=none stroke='", color,
                "' stroke-width=2 stroke-linejoin=round points='", pts, "'/>",
            )
        legend.write(
            "<li><i style='background:", color, "'></i>", html_escape(names[si] if si < len(names) else String()),
            " <b>", _n(Int64(n)), "</b></li>",
        )
    svg.write("</svg>")
    legend.write("</ul>")
    return String(
        svg, legend if len(sorted) > 1 else String(),
        "<p class=mute>", day(t0), " to ", day(t1), "; ", note, "</p></div>",
    )


def chart_view(param: String) -> String:
    """The tab of the chart over time `?chart=` names (`commits`, `issues`),
    else the default, `lines` (Lines of Mojo)."""
    if param == "commits" or param == "issues":
        return param
    return String("lines")


comptime OVER_TIME_HELP = (
    "<b>Lines of Mojo</b>: its lines of Mojo at each commit mojo_history read."
    " <b>Commits</b>: those commits (the first-parent history from HEAD) counted up over time;"
    " the total is the Commits tile's."
    " <b>Issues</b>: issues and pull requests together (GitHub's issues list has both), counted"
    " up over time by when they were opened, and beside them the ones closed or merged;"
    " from mojo.issues, once mojo_issues has read the repo."
)


comptime REPO_CI_HELP = (
    "<b>CI</b>: what the repo's own GitHub Actions workflows said of the commit that moved it"
    " to that Mojo version, linked to the commit's checks on GitHub. Runs GitHub starts by"
    " itself (code scanning's default setup, Pages) are left out, and what a workflow does"
    " isn't looked at. Read by mojo_ci while GitHub still lists the commit's runs."
)


def _ci_cell(ci: List[CiRow], kind: String, sha: String, gh: String) -> String:
    """The CI cell of a migration's row: the state of its commit's row of
    mojo.migration_ci, linked to the commit's checks; a dash for a commit
    mojo_ci hasn't an answer for, and for a change that isn't of Mojo
    version."""
    var dash = String("<td><span class=mute>&ndash;</span></td>")
    if kind != "mojo_version":
        return dash^
    var found = ci_at(ci, sha)
    if not found:
        return dash^
    ref r = found.value()
    if r.state == "none":
        return String("<td class=soft>no runs</td>")
    if r.state != "passed" and r.state != "failed" and r.state != "running":
        return dash^
    return String(
        "<td><a href='", gh, "/commit/", html_escape(sha), "/checks' rel=noopener title='",
        r.passed, " passed and ", r.failed, " failed of ", r.runs, " workflow runs'>",
        r.state, "</a></td>",
    )


def _tab(repo: String, view: String, label: String, on: Bool) -> String:
    """A tab of `_over_time`: a link to the page with that chart, so it works
    without JS, which then switches the panels in place."""
    return String(
        "<a role=tab id='tab-", view, "' data-view=", view, " href='/repos/", html_escape(repo),
        String("?chart=", view) if view != "lines" else String(), "#over-time' aria-selected=",
        "true" if on else "false", " aria-controls='chart-", view, "'>", label, "</a>",
    )


def _count_label(title: String, n: Int64) -> String:
    return String(title, " <span class=mute>&middot; ", _n(n), "</span>")


comptime TABS_JS = (
    "<script>(()=>{const s=document.getElementById('over-time');if(!s)return;"
    "const ts=s.querySelectorAll('[role=tab]');ts.forEach(t=>t.addEventListener('click',e=>{"
    "if(e.metaKey||e.ctrlKey||e.shiftKey||e.altKey||e.button)return;e.preventDefault();"
    "ts.forEach(o=>{const on=o===t;o.setAttribute('aria-selected',String(on));"
    "document.getElementById(o.getAttribute('aria-controls')).hidden=!on});"
    "const u=new URL(location.href),v=t.dataset.view;"
    "if(v==='lines')u.searchParams.delete('chart');else u.searchParams.set('chart',v);"
    "history.replaceState(null,'',u.pathname+u.search+u.hash)}))})()</script>"
)
"""Switches `_over_time`'s tabs without a reload, keeping `?chart=` in the
address; without JS each tab is a link to the page with its chart."""


def over_time(repo: String, l: Library, data: RepoData, view: String) -> String:
    """The tabs "Lines of Mojo · n | Commits · n | Issues · n" and their
    charts, `view`'s shown: Lines of Mojo (`_chart`), the commits counted up
    over time, and the issues and pull requests opened and closed (the empty
    state before mojo_issues has read the repo)."""
    ref x = data.issues
    var read = x.total() > 0
    var h = String(
        "<section id=over-time><div class=tabbar><div class=tabs role=tablist aria-label='Over time'>",
        _tab(repo, "lines", _count_label("Lines of Mojo", l.mojo_lines), view == "lines"),
        _tab(repo, "commits", _count_label("Commits", Int64(l.commits)), view == "commits"),
        _tab(
            repo, "issues",
            _count_label("Issues", Int64(x.total())) if read else String(
                "Issues <span class=mute>&middot; &ndash;</span>"
            ),
            view == "issues",
        ),
        "</div>", _help("over-time-help", "these charts", OVER_TIME_HELP), "</div>",
    )
    h.write(
        "<div id=chart-lines role=tabpanel aria-labelledby=tab-lines", " hidden" if view != "lines" else "", ">",
        _chart(data.pts), "</div>",
    )
    h.write(
        "<div id=chart-commits role=tabpanel aria-labelledby=tab-commits", " hidden" if view != "commits" else "", ">",
    )
    if len(data.pts) == 0:
        h.write(_empty("No commits read yet", "The history pipeline hasn't reached this repository."))
    else:
        var series = List[List[Int64]]()
        series.append(commit_times(data.pts))
        var names: List[String] = ["Commits"]
        var colors: List[String] = ["var(--ember)"]
        h.write(
            _cum_chart(
                series, names, colors, "commits over time",
                String(_n(Int64(l.commits)), " commits, counted up by commit date"),
            )
        )
    h.write(
        "</div><div id=chart-issues role=tabpanel aria-labelledby=tab-issues", " hidden" if view != "issues" else "", ">",
    )
    if not read:
        h.write(_empty("No issues read yet", String(
            "<a href='", MORCA_UI, "/pipelines/mojo_issues' rel=noopener>mojo_issues</a>",
            " hasn't read this repository's issues and pull requests yet.",
        )))
    else:
        var series = List[List[Int64]]()
        series.append(x.opened_at.copy())
        series.append(x.closed_at.copy())
        var names: List[String] = ["Opened", "Closed or merged"]
        var colors: List[String] = ["var(--c0)", "var(--c2)"]
        h.write(
            _cum_chart(
                series, names, colors, "issues and pull requests opened and closed over time",
                String(
                    _n(Int64(x.total())), " issues and pull requests opened (",
                    _n(Int64(x.open_issues + x.closed_issues)), " issues, ",
                    _n(Int64(x.open_prs + x.merged_prs + x.closed_prs)), " pull requests), from GitHub by mojo_issues",
                ),
            )
        )
    h.write("</div></section>", TABS_JS)
    return h^


comptime RELEASES_SHOWN = 30


def _stars_chart(repo_months: List[MonthActivity], all_loaded: List[String]) raises -> String:
    """Stars and forks per month from GH Archive, over the months loaded but
    the one in progress (unless it's the only one)."""
    var loaded = all_loaded.copy()
    if len(loaded) > 1 and loaded[len(loaded) - 1] == _this_month():
        _ = loaded.pop()
    var counts = Dict[String, Int]()
    var top = 1
    var total = Int64(0)
    for ref a in repo_months:
        counts[String("stars|", a.month)] = Int(a.stars)
        counts[String("forks|", a.month)] = Int(a.forks)
        top = max(top, Int(a.stars), Int(a.forks))
        total += a.stars
    var names: List[String] = ["stars", "forks"]
    return _line_chart(
        loaded, names, counts, top,
        String("Line chart: stars and forks per month"),
        String("Stars (WatchEvents) and forks per month in GH Archive, ", loaded[0], " to ", loaded[len(loaded) - 1]),
        String(
            _n(total), " stars over the months of GH Archive loaded so far (",
            len(all_loaded), "; months in between aren't loaded yet), counted from its events.",
        ),
    )


def _stat(label: String, value: String, note: String = "") -> String:
    """One tile of the title block; `value` and `note` are already escaped."""
    return String(
        "<div class=stat><b>", label, "</b><span>", value, "</span>",
        String("<small>", note, "</small>") if note.byte_length() > 0 else String(),
        "</div>",
    )


def _deps_stat(l: Library) -> String:
    """The "Depends on" tile: the Mojo libraries of the census among its
    dependencies, of how many it declares."""
    if l.declared_deps < 0:
        return _stat("Depends on", _or_dash(String()), "dependencies not read yet")
    return _stat(
        "Depends on", _n(Int64(len(l.depends_on))),
        String("Mojo libraries, of ", l.declared_deps, " declared"),
    )


def _used_by_stat(l: Library) -> String:
    """The "Used by" tile, which counts the dependents through a fork of it
    too, and beside it the second degree, when it has dependents."""
    var note = String("census repos that depend on it")
    if len(l.used_by) > 0:
        note.write(" (", len(other_owners(l.repo, l.used_by)), " from other owners")
        if len(l.used_by_forks) > 0:
            note.write(", ", len(l.used_by_forks), " through forks")
        note.write(")")
    var h = _stat("Used by", _n(Int64(len(l.used_by))), note)
    if len(l.used_by) > 0:
        h += _stat("Second degree", _n(Int64(len(l.second_degree))), "more that depend on those")
    return h^


def _repo_links(repos: List[String]) -> String:
    """Repos as links to their pages, comma-separated."""
    var h = String()
    for i in range(len(repos)):
        if i > 0:
            h += ", "
        h.write("<a class=repo href='/repos/", html_escape(repos[i]), "'>", html_escape(repos[i]), "</a>")
    return h^


def _deps_section(l: Library) -> String:
    """What it depends on and what depends on it. `#used-by`, where its
    badge links, is always there: with the dependents (the badge's number), how many
    of them are from other owners, or that there are none yet."""
    var h = String("<h2>Dependencies</h2><div class=prose>")
    if len(l.depends_on) > 0:
        h.write("<p>Depends on ", _repo_links(l.depends_on), ".</p>")
    if len(l.used_by) > 0:
        var others = len(other_owners(l.repo, l.used_by))
        h.write(
            "<p id=used-by>Used by ", len(l.used_by), " census repo" if len(l.used_by) == 1 else " census repos",
            ", ", others, " from other owners: ", _repo_links(l.used_by), ".</p>",
        )
    else:
        h.write("<p id=used-by class=mute>No census repo depends on it yet.</p>")
    if len(l.used_by_forks) > 0:
        h.write("<p>Through a fork of it: ", _repo_links(l.used_by_forks), ".</p>")
    if len(l.second_degree) > 0:
        h.write("<p>Through those (second degree): ", _repo_links(l.second_degree), ".</p>")
    if len(l.declared) > 0:
        h.write("<p class=mute>Declared in its manifests at HEAD (toolchain left out): ")
        for i in range(len(l.declared)):
            if i > 0:
                h += ", "
            h.write("<code>", html_escape(l.declared[i]), "</code>")
        h.write(".</p>")
    h.write("</div>")
    return h^


def _category_stat(key: String) -> String:
    """The category tile, linking to the repos in it; nothing before the
    repo is embedded."""
    if key.byte_length() == 0:
        return String()
    return _stat(
        "Category",
        String("<a href='/repos?category=", html_escape(key), "'>", html_escape(category_title(key)), "</a>"),
        String(
            "<span title='From its description, and the ", VOTERS,
            " nearest of 72 hand-labelled repos by embedding (categories v", CATEGORIES_VERSION,
            "); about 4 in 5 agree with a hand label'>approximate</span>",
        ),
    )


def _issue_rows(rows: List[IssueRow], gh: String, pr: Bool) -> String:
    var h = String(
        "<div class=tbl><table><thead><tr><th>#</th><th>Title</th><th>",
        "Opened" if pr else "Updated", "</th>", "<th>State</th>" if pr else "<th>Labels</th>",
        "<th class=num>Comments</th></tr></thead><tbody>",
    )
    for ref r in rows:
        var state = String("open")
        if r.state != "open":
            state = String("merged") if r.merged_at > 0 else String("closed")
        var labels = String()
        for i in range(min(len(r.labels), 3)):
            labels.write(" <span class=chip>", html_escape(r.labels[i]), "</span>")
        h.write(
            "<tr><td class=mono><a href='", gh, "/", "pull" if pr else "issues", "/", r.number,
            "' rel=noopener>", r.number, "</a></td><td>", html_escape(r.title), "</td><td>",
            day(r.created_at if pr else r.updated_at), "</td><td>",
            state if pr else (labels if labels.byte_length() > 0 else String("<span class=mute>&ndash;</span>")),
            "</td><td class=num>", r.comments, "</td></tr>",
        )
    h.write("</tbody></table></div>")
    return h^


def _issues_section(x: RepoIssues, gh: String, embedded: Bool) -> String:
    """Its open issues and newest pull requests (mojo_issues); nothing before
    mojo_issues has fetched any."""
    if x.total() == 0:
        return String()
    var h = String(
        "<h2>Issues and pull requests</h2><p class=mute>",
        _n(Int64(x.open_issues)), " open and ", _n(Int64(x.closed_issues)), " closed issues; ",
        _n(Int64(x.open_prs)), " open, ", _n(Int64(x.merged_prs)), " merged and ",
        _n(Int64(x.closed_prs)), " closed pull requests, from GitHub by <a href='", MORCA_UI,
        "/pipelines/mojo_issues' rel=noopener>mojo_issues</a>.</p>",
    )
    if len(x.issues) > 0:
        h.write("<h3>Open issues</h3>", _issue_rows(x.issues, gh, False))
    if len(x.prs) > 0:
        h.write("<h3>Pull requests</h3>", _issue_rows(x.prs, gh, True))
    return h^


def _short_rev(rev: String) -> String:
    return String(rev[byte=:8]) if rev.byte_length() > 8 else rev


def _similar_section(repo: String, c: Cache) -> String:
    """The repos nearest it by embedding (`similar.nearest`), with the model
    and snapshot they're from; nothing before mojo_embed has run."""
    if c.embed_snapshot < 0:
        return String()
    var h = String("<h2>Similar repos</h2>")
    var near = c.similar.get(repo, List[Neighbor]())
    if len(near) == 0:
        h.write(_empty("Not embedded yet", "mojo_embed hasn't embedded this repository's description yet."))
        return h^
    h.write(
        "<div class=tbl><table><thead><tr><th>Repo</th><th>Description</th>",
        "<th class=num>Similarity</th></tr></thead><tbody>",
    )
    for ref n in near:
        var desc = String()
        var other = c.find(n.repo)
        if other:
            desc = other.value().description
        h.write(
            "<tr><td><a class=repo href='/repos/", html_escape(n.repo), "'>", html_escape(n.repo),
            "</a></td><td class=soft>", _or_dash(desc), "</td><td class=num>",
            Int(n.score * 100 + 0.5), "%</td></tr>",
        )
    h.write(
        "</tbody></table></div><p class=mute>By the cosine of the embeddings of each repo's name, ",
        "description and topics: <code>", html_escape(c.embed_model), "</code> at <code>",
        html_escape(_short_rev(c.embed_rev)), "</code>, from snapshot ", c.embed_snapshot,
        " of mojo.repo_embeddings, which <a href='", MORCA_UI,
        "/pipelines/mojo_embed' rel=noopener>mojo_embed</a> writes.</p>",
    )
    return h^


def _version_stat(l: Library) -> String:
    """The Mojo version tile: the detected version and where it was read
    (`24.4`, from CI), else why there is none, and the estimate by date, kept
    apart from it."""
    var est = String()
    if l.version_estimate.byte_length() > 0:
        est = String("~", html_escape(l.version_estimate), " by date")
    if usable(l.mojo_version):
        var note = String("from ", html_escape(source_label(l.version_source)))
        if l.version_file.byte_length() > 0:
            note += String(": ", html_escape(l.version_file))
        return _stat("Mojo version", html_escape(l.mojo_version), note)
    var why = unversioned(l.commits, tool_code(l.tooling))
    var note = String("no manifest or lock file; nothing states a version") if why == "no-manifest" else String(
        "unknown: its manifest names no Mojo version" if l.commits > 0 else "unknown: history not read yet"
    )
    if est.byte_length() > 0:
        return _stat(
            "Mojo version",
            String("<span class=mute>", html_escape(why.replace("-", " ")), "</span>"),
            String(note, "; <span title='the Mojo release current at the last Mojo commit; a guess'>", est, "</span>"),
        )
    return _stat("Mojo version", _or_dash(String()), note)


def _incidental_line(l: Library) -> String:
    """For an incidental Mojo repo, the line that says so and why; else ""."""
    if not is_incidental(l.found_by, l.mojo_lines, l.commits):
        return String()
    return String(
        "<p class=cov><b>Counted as incidental Mojo.</b> ", html_escape(incidental_why(l.mojo_lines)),
        " <a href='/repos?incidental=1'>The Repos table with them</a>.</p>",
    )


def _formerly(aliases: List[String]) -> String:
    """" · formerly a/b, c/d": the names a renamed or transferred repo had,
    or ""."""
    if len(aliases) == 0:
        return String()
    var out = String(" &middot; formerly ")
    for i in range(len(aliases)):
        out.write(", " if i > 0 else "", html_escape(aliases[i]))
    return out^


def repo_page(req: Request, c: Cache) raises -> Response:
    try:
        var repo = String(req.param("owner"), "/", req.param("name"))
        var found = c.find(repo)
        if not found:
            var moved = c.moved_to(repo)
            if moved.byte_length() > 0:
                return redirect(String("/repos/", moved), 301)
            return not_found(req.url)
        var l = found.value().copy()
        var data = c.data(repo)
        ref pts = data.pts
        ref ms = data.ms
        var today = _now_days()
        var gh = String("https://github.com/", html_escape(repo))
        var h = String(
            "<div class=head><h1><span class=owner>", html_escape(req.param("owner")),
            " /</span> ", html_escape(req.param("name")), "</h1>",
            "<p class=desc>", html_escape(l.description), "</p>",
            _chips(l.topics, 100),
            "<p class=meta><a href='", gh, "' rel=noopener>GitHub &#8599;</a> &middot; first seen in GH Archive ",
            day(l.first_seen), " (", html_escape(l.found_by), ")",
            " &middot; ", _n(l.mojo_lines), " lines of Mojo in ", _n(l.mojo_files), " files at the last of ",
            l.commits, " commits (", day(l.first_commit), " to ", day(l.last_commit), ")",
            String(" &middot; <strong>archived</strong>") if l.archived else String(),
            _formerly(l.aliases),
            String(" &middot; GitHub says <strong>", html_escape(l.state), "</strong>")
                if l.state.byte_length() > 0 and l.state != "ok" and l.state != "renamed" else String(),
            "</p>", _incidental_line(l), "<div class=stats>",
            _stat("Stars", _n(l.stars), String("as of ", day_text(l.stats_as_of)) if l.stats_as_of > 0 else String("when found")),
            _stat("Forks", _n(l.forks), String("as of ", day_text(l.stats_as_of)) if l.stats_as_of > 0 else String("when found")),
            _deps_stat(l),
            _used_by_stat(l),
            _stat("Open issues", _n(l.open_issues)) if l.stats_as_of > 0 else String(),
            _stat("Watchers", _n(l.watchers)) if l.stats_as_of > 0 else String(),
            _stat("Created", day(l.created_at), String(_age(l.created_at, today), " ago") if l.created_at else String()),
            _stat("Lines of Mojo", _n(l.mojo_lines), String(_n(l.mojo_files), " files")),
            _stat("Commits", _n(Int64(l.commits)), String(day(l.first_commit), " to ", day(l.last_commit)) if l.commits > 0 else String()),
            _contributors_stat(data.contributors),
            _version_stat(l),
            _category_stat(c.category_of(repo)),
            _stat("Tooling", _or_dash(l.tooling)),
            _stat("Packaging", _or_dash(l.packaging)),
            _stat("License", _or_dash(l.license)),
            "</div></div>",
            "<h2>Over time</h2>", over_time(repo, l, data, chart_view(req.query_param("chart"))),
            _deps_section(l),
            badges_section(repo),
            _similar_section(repo, c),
            "<h2>Stars per month</h2>",
        )
        ref loaded = c.loaded
        if len(loaded) == 0:
            h.write(_empty("No activity yet", "The activity pipeline hasn't counted this repository's GH Archive events yet."))
        else:
            h.write(_stars_chart(data.acts, loaded))
        h.write(_contributors_section(data.contributors))
        h.write("<h2>Releases and tags</h2>")
        ref rels = data.rels
        if len(rels) == 0:
            h.write(_empty("No releases or tags", "No published release in the GH Archive days loaded, and no git tag in the clone."))
        else:
            h.write(
                "<div class=tbl><table><thead><tr><th>Date</th><th>Tag</th><th>Name</th>",
                "<th>From</th><th>Mojo version</th><th>Commit</th></tr></thead><tbody>",
            )
            for i in range(min(len(rels), RELEASES_SHOWN)):
                ref x = rels[i]
                var commit = String("<span class=mute>&ndash;</span>")
                if x.commit.byte_length() > 0:
                    commit = String(
                        "<a class=mono href='", gh, "/commit/", html_escape(x.commit), "' rel=noopener>",
                        html_escape(String(x.commit[byte=:10])), "</a>",
                    )
                h.write(
                    "<tr><td>", day(x.at), "</td><td class='mono soft'><a href='", gh, "/releases/tag/",
                    html_escape(x.tag), "' rel=noopener>", html_escape(x.tag), "</a>",
                    " <span class=chip>pre-release</span>" if x.prerelease else "",
                    "</td><td class=soft>", _or_dash(x.name), "</td><td>",
                    "GitHub release" if x.source == "release" else "git tag",
                    "</td><td class=mono>", _or_dash(x.mojo_version), "</td><td>", commit, "</td></tr>",
                )
            h.write("</tbody></table></div>")
            if len(rels) > RELEASES_SHOWN:
                h.write(
                    "<p class=mute>The latest ", RELEASES_SHOWN, " of ", len(rels),
                    "; all of them are in <a href='/api/repos/", html_escape(repo), "'>the JSON</a>.</p>",
                )
        h.write(_issues_section(data.issues, gh, True))
        # The CI column only for a repo mojo_ci has an answer for.
        var with_ci = len(data.ci) > 0
        h.write("<h2>Migrations", _help("h-repo-ci", "the CI column", REPO_CI_HELP) if with_ci else "", "</h2>")
        if len(ms) == 0:
            h.write(_empty("No migrations recorded", "No change of Mojo version or tooling between the commits read so far."))
        else:
            h.write(
                "<div class=tbl><table><thead><tr><th>Date</th><th>What</th><th>From</th><th>To</th>",
                "<th>Commit</th>", "<th>CI</th>" if with_ci else "", "</tr></thead><tbody>",
            )
            for ref m in ms:
                h.write(
                    "<tr><td>", day(m.at), "</td><td>", html_escape(m.kind), "</td><td class=mono>",
                    _or_dash(m.from_value), "</td><td class=mono>", _or_dash(m.to_value),
                    "</td><td><a class=mono href='", gh, "/commit/", html_escape(m.sha), "' rel=noopener>",
                    html_escape(String(m.sha[byte=:10])), "</a></td>",
                    _ci_cell(data.ci, m.kind, m.sha, gh) if with_ci else String(), "</tr>",
                )
            h.write("</tbody></table></div>")
        h.write("<h2>Commits</h2>")
        if len(pts) == 0:
            h.write(_empty("No commits read yet", "The history pipeline hasn't reached this repository."))
        else:
            var typed = typed_commits(pts, data.ms)
            var types = List[String]()
            for ref t in typed:
                types.append(t.main)
            var subjects = has_subjects(pts)
            if subjects:
                h.write(_types_line(types))
            h.write(
                "<div class=tbl><table><thead><tr><th>Date</th><th>Commit</th>",
                "<th>Type</th><th>Subject</th>" if subjects else "",
                "<th class=num>Lines of Mojo</th><th>Tooling</th><th>Mojo version</th></tr></thead><tbody>",
            )
            var i = len(pts)
            var stop = max(i - COMMITS_SHOWN, 0)
            while i > stop:
                i -= 1
                ref p = pts[i]
                h.write(
                    "<tr><td>", day(p.at), "</td><td><a class=mono href='", gh, "/commit/",
                    html_escape(p.sha), "' rel=noopener>", html_escape(String(p.sha[byte=:10])),
                    "</a></td>",
                )
                if subjects:
                    h.write(
                        "<td", " title='From its files: the nearest hand-labelled commits&#39; type'"
                        if typed[i].by == "files" else "", ">", commit_type_title(types[i]),
                    )
                    for ref s in typed[i].secondary:
                        h.write(" <span class=mute>+", commit_type_title(s).lower(), "</span>")
                    h.write("</td><td>", html_escape(p.subject), "</td>")
                h.write(
                    "<td class=num>", _n(p.lines), "</td><td>", _or_dash(p.tooling),
                    "</td><td class=mono>", _or_dash(p.version), "</td></tr>",
                )
            h.write("</tbody></table></div>")
            if len(pts) > COMMITS_SHOWN:
                h.write(
                    "<p class=mute>The latest ", COMMITS_SHOWN, " of ", len(pts),
                    " commits; all of them are in <a href='/api/repos/", html_escape(repo), "'>the JSON</a>.</p>",
                )
        return _page(repo, h^, "repos", description=repo_line(l), alternate=String("/api/repos/", repo))
    except e:
        return internal_error(String(e))


def repo_line(l: Library) -> String:
    """A repo page's meta description: what GitHub says it is, then its size
    and Mojo version."""
    var out = String(l.repo, ": ")
    var d = String(l.description.strip())
    if d.byte_length() > 0:
        out.write(d, "" if d.endswith(".") else ".", " ")
    out.write(_n(l.mojo_lines), " lines of Mojo in ", _n(l.mojo_files), " files")
    if usable(l.mojo_version):
        out.write(", Mojo ", l.mojo_version)
    out.write(", in the Mojo ecosystem census.")
    return out^


def _types_line(types: List[String]) -> String:
    """`Feature 40% · Fix 20% · ...` over the commits with a subject."""
    var counts = Dict[String, Int]()
    var n = 0
    for ref t in types:
        if t.byte_length() > 0:
            counts[t] = counts.get(t, 0) + 1
            n += 1
    if n == 0:
        return String()
    var out = String(
        "<p class=sub><span title='From each commit&#39;s subject, by rules: a conventional",
        " prefix (fix:, feat:), a Mojo version change, else its first word; when those say",
        " nothing, from the kinds of files it changed, like the nearest hand-labelled commits.",
        " A +test or +docs after a type: that part of the commit too. Approximate.'>",
        "Commit types</span>: ",
    )
    var first = True
    for ref k in commit_type_keys():
        var c = counts.get(k, 0)
        if c == 0:
            continue
        if not first:
            out += " &middot; "
        first = False
        out.write(commit_type_title(k), " ", (c * 100 + n // 2) // n, "%")
    out += "</p>"
    return out^


def _contributors_stat(x: RepoContributors) -> String:
    """The Contributors tile: distinct commit authors and co-authors, and
    the new ones in the latest month with a commit."""
    if x.total == 0:
        return _stat("Contributors", _or_dash(String()), "not read yet")
    var last = x.months[len(x.months) - 1].copy()
    return _stat(
        "Contributors", _n(Int64(x.total)),
        String(last.new, " new in ", last.month) if last.new > 0 else String("commit authors, bots left out"),
    )


def _month_index(month: String) raises -> Int:
    """Months since 1970-01 of a `YYYY-MM`."""
    return (Int(month[byte=0:4]) - 1970) * 12 + Int(month[byte=5:7]) - 1


def _contributors_section(x: RepoContributors) raises -> String:
    """People with a commit per month, and the new ones, over the months from
    its first commit to its last; nothing before its contributors are read."""
    if len(x.months) == 0:
        return String()
    var first = _month_index(x.months[0].month)
    var last = _month_index(x.months[len(x.months) - 1].month)
    var months = List[String]()
    for m in range(first, last + 1):
        months.append(month_label(m))
    var counts = Dict[String, Int]()
    var top = 1
    for ref m in x.months:
        counts[String("contributors|", m.month)] = m.active
        counts[String("new|", m.month)] = m.new
        top = max(top, m.active)
    var names: List[String] = ["contributors", "new"]
    return String(
        "<h2>Contributors per month</h2>",
        _line_chart(
            months, names, counts, top,
            String("Line chart: contributors and new contributors per month"),
            String("People with a commit each month, and the ones with their first, ", months[0], " to ", months[len(months) - 1]),
            String(
                _n(Int64(x.total)), " people authored or co-authored its commits (every commit reachable from",
                " HEAD, Co-authored-by trailers included, bots left out), counted by email.",
            ),
        ),
    )
