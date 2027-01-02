"""The console's Repos page (`/repos`, sorted and filtered by its query) and
Search page (`/search?q=`), which share the repos table."""

from flare.http import Request, Response, html_escape, internal_error
from listing import (
    ListQuery,
    left_out,
    list_url,
    new_bit,
    parse_list_query,
    select_repos,
    sorted_by,
    with_active,
    with_category,
    with_estimate,
    with_forge,
    with_incidental,
    with_new,
    with_version,
)
from model import Library, day
from categories import category_keys, category_title
from incidental import INCIDENTAL_LINES
from querymodel import Related, related
from forge import ForgePackage, forge_url
from search import names_score, search_score, url_decode, url_encode

from console_cache import Cache
from console_layout import _age, _chips, _empty, _gone_mark, _help, _n, _now_days, _or_dash, _page
from console_pages import page_json, page_line


def _th(label: String, key: String, q: ListQuery, sortable: Bool, num: Bool = True) -> String:
    """A column header; a sortable one links to the table sorted by it (the
    same column again flips the direction) and shows the current order."""
    var cls = String(" class=num") if num else String()
    if not sortable:
        return String("<th", cls, ">", label, "</th>")
    var cur = q.sort == key
    var aria = String()
    var arrow = String()
    if cur:
        aria = String(" aria-sort=ascending") if q.asc else String(" aria-sort=descending")
        arrow = String(" &#9650;") if q.asc else String(" &#9660;")
    return String(
        "<th", cls, aria, "><a href='", html_escape(list_url(sorted_by(q, key))), "'>", label, arrow, "</a></th>"
    )


def _libs_table(
    libs: List[Library], idx: List[Int], today: Int, q: ListQuery, sortable: Bool,
    c30: List[Int64] = List[Int64](),
    packages: List[List[ForgePackage]] = List[List[ForgePackage]](),
) -> String:
    """The Repos table: the repos `idx` of `libs`, in that order. The Repos
    page sorts it by its column headers; search results are in rank order.
    `packages` are each of `idx`'s on mojo-forge, under its name when given."""
    var h = String(
        "<div class=tbl><table><thead><tr><th>Repository</th>",
        _th("Lines of Mojo", "lines", q, sortable), _th("Files", "files", q, sortable),
        "<th class=num>Commits</th>", _th("Commits, 30 days", "commits30", q, sortable) if len(c30) > 0 else String(),
        "<th>Age</th><th>Created</th>",
        "<th>Mojo version</th><th>Tooling</th>", _th("Stars", "stars", q, sortable),
        _th("Forks", "forks", q, sortable), _th("Used by", "used_by", q, sortable),
        "</tr></thead><tbody>",
    )
    for k in range(len(idx)):
        var i = idx[k]
        ref l = libs[i]
        var lines = _n(l.mojo_lines) if l.commits > 0 else String("<span class=mute>not read</span>")
        h.write(
            "<tr><td><a class=repo href='/repos/", html_escape(l.repo), "'>", html_escape(l.repo),
            "</a>", _gone_mark(l.state), 
            String("<div>", package_links(packages[k]), "</div>") if len(packages) > 0 else String(),
            _chips(l.topics), "</td><td class=num>", lines, "</td><td class=num>",
            _n(l.mojo_files), "</td><td class=num>", l.commits, "</td>",
            String("<td class=num>", c30[i], "</td>") if len(c30) > 0 else String(), "<td>",
            _age(l.created_at, today), "</td><td>", day(l.created_at),
            "</td><td class='mono soft'>", _version_cell(l), "</td><td>",
            _or_dash(l.tooling), "</td><td class=num>", _n(l.stars), "</td><td class=num>",
            _n(l.forks), "</td><td class=num>", _n(Int64(len(l.used_by))), "</td></tr>",
        )
    h.write("</tbody></table></div>")
    return h^


def package_links(packages: List[ForgePackage]) -> String:
    """`packages` with their versions, one a line, each a link to its page on
    prefix.dev."""
    var h = String()
    for i in range(len(packages)):
        ref p = packages[i]
        h.write(
            "<br>" if i > 0 else "", "<a href='", html_escape(forge_url(p.package)), "' rel=noopener>",
            html_escape(p.package), "</a> <span class=mute>", html_escape(p.version), "</span>",
        )
    return h^


def packages_of(c: Cache, idx: List[Int]) raises -> List[List[ForgePackage]]:
    """What each of the repos `idx` publishes on mojo-forge."""
    var out = List[List[ForgePackage]]()
    for i in idx:
        out.append(c.details[c.libs[i].repo].forge.copy() if c.libs[i].repo in c.details else List[ForgePackage]())
    return out^


def _version_cell(l: Library) -> String:
    """The detected version, or, muted, the estimate by date with a `~`."""
    if l.mojo_version.byte_length() > 0:
        return html_escape(l.mojo_version)
    if l.version_estimate.byte_length() > 0:
        return String(
            "<span class=mute title='estimated by date: the Mojo release current at its last Mojo commit'>~",
            html_escape(l.version_estimate), "</span>",
        )
    return _or_dash(String())


def _list_query(req: Request) -> ListQuery:
    return parse_list_query(
        req.query_param("sort"), req.query_param("dir"),
        url_decode(req.query_param("version")), req.query_param("active"),
        req.query_param("new"), req.query_param("estimate"), req.query_param("category"),
        req.query_param("incidental"), req.query_param("forge"),
    )


def _raw_query(req: Request) -> String:
    """The part of the URL after `?`, before any `#`; empty for none."""
    var q = req.url.find("?").or_else(-1)
    if q < 0:
        return String()
    var s = String(req.url[byte = q + 1 :])
    var hash = s.find("#").or_else(-1)
    if hash >= 0:
        var cut = String(s[byte=:hash])
        s = cut^
    return s^


def _left_out(q: ListQuery, c: Cache, i: Int) -> Bool:
    """Whether `q` leaves repo `i` out of the page and its counts."""
    return left_out(q, i, c.incidental, c.forged)


def incidental_count(c: Cache) -> Int:
    var n = 0
    for b in c.incidental:
        if b:
            n += 1
    return n


def _filter_options(q: ListQuery, c: Cache) -> String:
    """The version families and the activity filter as links, with how many
    repos each has under the other filter; the ones in use are marked."""
    var per = Dict[String, Int]()
    var total = 0
    for i in range(len(c.libs)):
        if _left_out(q, c, i):
            continue
        if q.active and not c.active[i]:
            continue
        if q.new.byte_length() > 0 and c.news[i] & new_bit(q.new) == 0:
            continue
        if q.category.byte_length() > 0 and (i >= len(c.categories) or c.categories[i] != q.category):
            continue
        var bucket = c.est_buckets[i] if q.estimate else c.buckets[i]
        per[bucket] = per.get(bucket, 0) + 1
        total += 1
    var h = String("<div class=filters><span class=label>Mojo version</span>")
    h.write(
        "<a class='chip", " on" if q.version.byte_length() == 0 else "", "' href='",
        html_escape(list_url(with_version(q, String()))), "'>any (", total, ")</a>",
    )
    ref ov = c.on_forge.ov if q.forge else c.all.ov
    for ref f in (ov.est_buckets.copy() if q.estimate else ov.buckets.copy()):
        var n = per.get(f, 0)
        if n == 0 and q.version != f:
            continue
        h.write(
            "<a class='chip", " on" if q.version == f else "", "' href='",
            html_escape(list_url(with_version(q, f))), "'>", html_escape(f), " (", n, ")</a>",
        )
    h.write(
        "<span class=label>Versions</span>",
        "<a class='chip", " on" if not q.estimate else "", "' href='",
        html_escape(list_url(with_estimate(q, False))), "'>detected</a>",
        "<a class='chip", " on" if q.estimate else "", "' href='",
        html_escape(list_url(with_estimate(q, True))),
        "' title='A repo with no detected version counts under the Mojo release current at its last Mojo commit'>",
        "detected + estimated by date</a>",
    )
    h.write("<span class=label>Activity</span>")
    h.write(
        "<a class='chip", " on" if not q.active else "", "' href='",
        html_escape(list_url(with_active(q, False))), "'>any</a>",
        "<a class='chip", " on" if q.active else "", "' href='",
        html_escape(list_url(with_active(q, True))), "'>active in the last year</a>",
    )
    if len(c.categories) == len(c.libs) and c.embed_snapshot >= 0:
        var cats = Dict[String, Int]()
        var all = 0
        for i in range(len(c.libs)):
            if _left_out(q, c, i):
                continue
            if q.active and not c.active[i]:
                continue
            if q.new.byte_length() > 0 and c.news[i] & new_bit(q.new) == 0:
                continue
            var b = c.est_buckets[i] if q.estimate else c.buckets[i]
            if q.version.byte_length() > 0 and b != q.version and (c.est_families[i] if q.estimate else c.families[i]) != q.version:
                continue
            cats[c.categories[i]] = cats.get(c.categories[i], 0) + 1
            all += 1
        h.write(
            "<span class=label title='Approximate: by description, and the nearest of 72 hand-labelled repos'>Category</span>",
            "<a class='chip", " on" if q.category.byte_length() == 0 else "", "' href='",
            html_escape(list_url(with_category(q, String()))), "'>any (", all, ")</a>",
        )
        for ref key in category_keys():
            var n = cats.get(key, 0)
            if n > 0 or q.category == key:
                h.write(
                    "<a class='chip", " on" if q.category == key else "", "' href='",
                    html_escape(list_url(with_category(q, key))), "'>", html_escape(category_title(key)),
                    " (", n, ")</a>",
                )
    h.write("<span class=label>First commit</span>")
    var news: List[String] = ["", "month", "last-month", "30d"]
    var titles: List[String] = ["any", "this month", "last month", "last 30 days"]
    for k in range(4):
        h.write(
            "<a class='chip", " on" if q.new == news[k] else "", "' href='",
            html_escape(list_url(with_new(q, news[k]))), "'>", titles[k], "</a>",
        )
    var inc = incidental_count(c)
    if inc > 0 and not q.forge:
        h.write(
            "<span class=label title='", incidental_title(), "'>Incidental Mojo</span>",
            "<a class='chip", " on" if not q.incidental else "", "' href='",
            html_escape(list_url(with_incidental(q, False))), "'>left out</a>",
            "<a class='chip", " on" if q.incidental else "", "' href='",
            html_escape(list_url(with_incidental(q, True))), "'>included (", inc, ")</a>",
        )
    h.write("</div>")
    return h^


def incidental_title() -> String:
    """What incidental Mojo means, in a line for a tooltip."""
    return String(
        "Repos that entered the census only through a pushed commit that changed a .mojo file, with no Mojo in",
        " their name or description, and have fewer than ",
        INCIDENTAL_LINES, " lines of Mojo",
    )


def _filter_chips(q: ListQuery) -> String:
    """The filters in use, each a chip that removes it."""
    if not q.has_filter():
        return String()
    var h = String("<div class=filters><span class=label>Filters</span>")
    if q.version.byte_length() > 0:
        h.write(
            "<a class='chip on' href='", html_escape(list_url(with_version(q, String()))),
            "' aria-label='Remove the version filter'>version ",
            html_escape(q.version), " (estimated by date too)" if q.estimate else "", " &times;</a>",
        )
    if q.active:
        h.write(
            "<a class='chip on' href='", html_escape(list_url(with_active(q, False))),
            "' aria-label='Remove the activity filter'>active in the last year &times;</a>",
        )
    if q.new.byte_length() > 0:
        var what = String("new this month")
        if q.new == "last-month":
            what = String("new last month")
        elif q.new == "30d":
            what = String("new in the last 30 days")
        h.write(
            "<a class='chip on' href='", html_escape(list_url(with_new(q, String()))),
            "' aria-label='Remove the new repos filter'>", what, " &times;</a>",
        )
    if q.category.byte_length() > 0:
        h.write(
            "<a class='chip on' href='", html_escape(list_url(with_category(q, String()))),
            "' aria-label='Remove the category filter'>", html_escape(category_title(q.category)), " &times;</a>",
        )
    h.write("</div>")
    return h^


def repos_page(req: Request, c: Cache) raises -> Response:
    try:
        var q = _list_query(req)
        var idx = select_repos(
            q, c.lines, c.files, c.stars,
            c.est_buckets if q.estimate else c.buckets, c.active,
            c.est_families if q.estimate else c.families, c.news, c.commits30,
            c.forks, c.used_by, c.categories, c.incidental, c.forged,
        )
        var other = list_url(with_forge(q, not q.forge))
        var about = String(
            "The Mojo repos that publish a package on mojo-forge, the community channel, with their packages and versions."
        ) if q.forge else page_line("/repos")
        var json = String("/api/repos?forge=1") if q.forge else page_json("/repos")
        var h = String(
            "<h1>Mojo repos", " on mojo-forge" if q.forge else "", "</h1><p class=sub>Mojo repos, versions and growth, counted",
            " from GH Archive by magmalake. Not affiliated with Modular.</p>",
        )
        if len(c.libs) == 0:
            h.write(
                _empty(
                    "No repos yet",
                    "The lake is still filling. The pipelines read GH Archive an hour at a"
                    " time and write a row here for each repository they find Mojo in,"
                    " so this page fills in as they catch up.",
                )
            )
            return _page(
                "Repos", h^, "repos", description=about, alternate=json, forge=q.forge, other=other,
            )
        # On mojo-forge no repo is left out for being incidental.
        var inc = 0 if q.forge else incidental_count(c)
        var counted = len(c.libs) if q.incidental else len(c.libs) - inc
        if q.forge:
            counted = c.on_forge.ov.repos
        var inc_note = String()
        if inc > 0:
            inc_note = String(
                " <a href='", html_escape(list_url(with_incidental(q, not q.incidental))), "' title='",
                incidental_title(), "'>", String(inc) if not q.incidental else String("The"), " incidental Mojo ",
                "repo" if inc == 1 and not q.incidental else "repos",
                String(" left out") if not q.incidental else String(" are included"), "</a>.",
            )
        h.write(
            "<p class=lead><strong>", len(idx), " repo" if len(idx) == 1 else " repos",
            "</strong>", " of " if q.has_filter() else "", String(counted) if q.has_filter() else "",
            (" that publishes on mojo-forge." if len(idx) == 1 else " that publish on mojo-forge.") if q.forge else " found in GH Archive.", inc_note,
            _help(
                "h-repos", "the Repos table",
                "Size is lines of Mojo at the last commit read; age is since GitHub created the"
                " repository. Click a column to sort.",
            ),
            "</p>",
            _filter_chips(q), _filter_options(q, c),
        )
        if len(idx) == 0:
            h.write(_empty("No repos match", "No repo has all of these filters. Remove one with the chips above."))
        else:
            h.write(
                _libs_table(
                    c.libs, idx, _now_days(), q, True, c.commits30,
                    packages_of(c, idx) if q.forge else List[List[ForgePackage]](),
                )
            )
        return _page(
                "Repos", h^, "repos", description=about, alternate=json, forge=q.forge, other=other,
            )
    except e:
        return internal_error(String(e))


def _matches(query: String, c: Cache, forge: Bool = False) raises -> List[Int]:
    """The indices into `c.libs` of the repos matching `query`, best match
    first; equal matches keep the Repos order (biggest first). With `forge`,
    only the repos on mojo-forge, which match by their packages too."""
    var hits = List[Int]()
    var scores = List[Int]()
    for i in range(len(c.libs)):
        ref l = c.libs[i]
        if forge and (i >= len(c.forged) or not c.forged[i]):
            continue
        var sc = names_score(l.repo, l.aliases, l.description, query, l.topics)
        if forge and l.repo in c.details:
            for ref p in c.details[l.repo].forge:
                sc = max(sc, search_score(p.package, p.summary, query))
        if sc > 0:
            hits.append(i)
            scores.append(sc)
    for i in range(1, len(hits)):
        var j = i
        while j > 0 and scores[j - 1] < scores[j]:
            scores.swap_elements(j - 1, j)
            hits.swap_elements(j - 1, j)
            j -= 1
    return hits^


def meaning_hits(c: Cache, qv: List[Float32], hits: List[Int], forge: Bool = False) -> List[Related]:
    """The repos related to the query by meaning (`querymodel.related`) that
    aren't text matches already, as indices into `c.libs`. With `forge`, only
    those on mojo-forge."""
    var out = List[Related]()
    if len(qv) == 0:
        return out^
    var at = Dict[String, Int]()
    for i in range(len(c.libs)):
        at[c.libs[i].repo] = i
    var skip = Dict[String, Bool]()
    for i in hits:
        skip[c.libs[i].repo] = True
    if forge:
        for i in range(len(c.libs)):
            if i >= len(c.forged) or not c.forged[i]:
                skip[c.libs[i].repo] = True
    for ref r in related(c.emb, qv, skip):
        var i = at.get(c.emb.repos[r.index], -1)
        if i >= 0:
            out.append(Related(i, r.score))
    return out^


def _meaning_table(c: Cache, rel: List[Related]) -> String:
    var h = String(
        "<div class=tbl><table><thead><tr><th>Repo</th><th>Description</th><th>Category</th>",
        "<th class=num>Similarity</th></tr></thead><tbody>",
    )
    for ref r in rel:
        ref l = c.libs[r.index]
        var cat = c.categories[r.index] if r.index < len(c.categories) else String()
        h.write(
            "<tr><td><a class=repo href='/repos/", html_escape(l.repo), "'>", html_escape(l.repo),
            "</a>", _gone_mark(l.state), "</td><td class=soft>", _or_dash(l.description), "</td><td>",
            _or_dash(category_title(cat) if cat.byte_length() > 0 else String()),
            "</td><td class=num>", Int(r.score * 100 + 0.5), "%</td></tr>",
        )
    h.write("</tbody></table></div>")
    return h^


def search(req: Request, c: Cache, qv: List[Float32] = List[Float32]()) raises -> Response:
    """The text matches, then (with a query vector `qv`) the repos related
    by meaning."""
    try:
        var q = String(url_decode(req.query_param("q")).strip())
        var forge = req.query_param("forge") == "1"
        var where = String("/search?q=", url_encode(q)) if q else String("/search")
        var other = where if forge else String(where, "&" if q else "?", "forge=1")
        var h = String("<h1>Search", " mojo-forge" if forge else "", "</h1>")
        if q.byte_length() == 0:
            h.write(
                _empty(
                    "Search the repos",
                    "Type part of a repository name, topic or description in the box above,"
                    " for example flare or http, or what you're looking for, like audio"
                    " processing. Names that match best come first, then repos related by meaning.",
                )
            )
            return _page(
                "Search", h^, "search", description="Search the Mojo repos by name, GitHub topic, description or meaning.",
                forge=forge, other=other,
            )
        var hits = _matches(q, c, forge)
        h.write(
            "<p class=lead>", len(hits), " ", "repo" if len(hits) == 1 else "repos",
            " on mojo-forge" if forge else "", " matching &ldquo;", html_escape(q),
            "&rdquo; in the repository name, ", "package names, " if forge else "", "GitHub topics or description.</p>",
        )
        var rel = meaning_hits(c, qv, hits, forge)
        if len(hits) == 0 and len(rel) == 0:
            h.write(_empty("No repos match", "Try a shorter word, or part of the owner or the name."))
            if forge:
                h.write("<p><a href='", html_escape(other), "'>Search every Mojo repo</a></p>")
        elif len(hits) > 0:
            h.write(
                _libs_table(
                    c.libs, hits, _now_days(), _list_query(req), False,
                    packages=packages_of(c, hits) if forge else List[List[ForgePackage]](),
                )
            )
        if len(rel) > 0:
            h.write(
                "<h2>Related by meaning",
                _help(
                    "h-meaning", "Related by meaning",
                    String(
                        "Repos whose name, description and topics are nearest the query by the"
                        " cosine of their embeddings, though the words may differ: the query is"
                        " embedded with ", html_escape(c.embed_model), " at ",
                        html_escape(String(c.embed_rev[byte=:8]) if c.embed_rev.byte_length() > 8 else c.embed_rev),
                        ", the model mojo_embed embeds the repos with.",
                    ),
                ),
                "</h2>", _meaning_table(c, rel),
            )
        return _page(
            String("Search: ", q), h^, "search", q,
            description=String("Mojo repos matching \"", q, "\" by name, GitHub topic, description or meaning."),
            alternate=String("/api/search?q=", url_encode(q), "&forge=1" if forge else ""),
            forge=forge, other=other,
        )
    except e:
        return internal_error(String(e))
