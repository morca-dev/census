"""The console's routes against `console_pages`: every link in /llms.txt
answers 200 through the console's own router, every route is either listed
or deliberately left out, and the text files, sitemap and meta tags are as
the pages say."""

from std.memory.alloc import unsafe_alloc
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from flare.http import Request, Response, Router

from checks import CheckRun
from forge import ForgePackage, summarize_forge
from console_ai import html_text
from console_badge import BADGE_CACHE, BRAND_COLOR, MISSING_CACHE, Badge, badge_svg, text_width, version_badge, version_text
from console_cache import Cache, RepoData
from console_repo import chart_view, month_counts, month_span
from issues import IssueRow
from console_layout import SITE_URL
from console_live import LiveData
from console_pages import api_pages, site_pages
from console_routes import console_router
from measures import Measure
from model import Library, Point
from querymodel import QueryModel
from search import url_encode
from swap import Swap
from weekly_issues import WeeklyIssue, current_links
from console_weekly import archive_body, issue_body
from console_overview import home_url, range_start


def _unlisted() -> List[String]:
    """Routes /llms.txt doesn't list as a page or JSON endpoint."""
    return [
        "/versions",  # a redirect to /migrations
        "/search",  # the search box's page; /api/search is listed
        "/checks",  # the data checks, for the operator
        "/llms.txt",
        "/llms-full.txt",
        "/sitemap.xml",
        "/robots.txt",
        "/weekly/feed.xml",  # This Week in Mojo's RSS; /weekly names it
        "/weekly/{week}",  # one issue; /weekly names the pattern
        "/.well-known/mcp-registry-auth",  # the MCP Registry's proof of the domain
        # The README badges; each repo's page has the Markdown (#241).
        "/badge/{owner}/{name}/used-by.svg",
        "/badge/{owner}/{name}/used-by.json",
        "/badge/{owner}/{name}/mojo.svg",
        "/badge/{owner}/{name}/mojo.json",
        "/mcp",  # the MCP server, POST only; /llms.txt names it apart (test_mcp)
        # The spotlight and blogs editor, behind a login (test_console_editor).
        "/editor/login",
        "/editor/logout",
        "/editor/spotlights",
        "/editor/spotlight",
        "/editor/spotlight/{owner}/{name}",
        "/editor/blogs",
        "/editor/weekly",
        "/editor/weekly/{week}",
    ]


def _lib(repo: String, description: String, topics: List[String], aliases: List[String] = List[String]()) -> Library:
    return Library(
        repo,
        description,
        1_700_000_000_000_000,
        1_700_000_000_000_000,
        "language",
        12,
        3,
        "MIT",
        100,
        4,
        1_700_000_000_000_000,
        1_710_000_000_000_000,
        2_000,
        10,
        "pixi",
        "25.1",
        topics.copy(),
        0,
        1,
        2,
        False,
        "ok",
        "",
        "pixi.lock",
        "",
        "",
        -1,
        List[String](),
        List[String](),
        List[String](),
        List[String](),
        List[String](),
        "rattler",
        aliases[0] if len(aliases) > 0 else repo,
        aliases.copy(),
    )


def _cache() raises -> Cache:
    """A built `Cache` of two repos, enough for every page to render."""
    var c = Cache()
    c.ready = True
    c.built_day = 20_400
    c.libs.append(_lib("acme/tomlkit", "A TOML reader", ["toml", "parser"]))
    # Found as old-owner/mojo-http, which it was called before a transfer
    # and a rename (#181): the tables key it by that name.
    c.libs.append(_lib("acme/http", "HTTP for Mojo", ["web"], ["old-owner/mojo-http"]))
    c.moved["old-owner/mojo-http"] = "acme/http"
    c.weekly.append(WeeklyIssue(
        "2026-W50", 1_765_800_000_000_000, "This Week in Mojo: Dec 7 to Dec 13, 2026",
        "Mojo gets a <faster> dict.", "<p>Mojo gets a faster dict.</p>\n<h2>Mojo</h2>\n<p>]]> stays text</p>\n",
    ))
    c.weekly.append(WeeklyIssue(
        "2026-W49", 1_765_200_000_000_000, "This Week in Mojo: Nov 30 to Dec 6, 2026",
        "A quiet week.", "<p>A quiet week.</p>\n",
    ))
    for ref l in c.libs:
        c.lines.append(l.mojo_lines)
        c.files.append(l.mojo_files)
        c.stars.append(l.stars)
        c.forks.append(l.forks)
        c.used_by.append(0)
        c.buckets.append("25.x")
        c.families.append("25.x")
        c.est_buckets.append("25.x")
        c.est_families.append("25.x")
        c.news.append(0)
        c.active.append(True)
        c.commits30.append(1)
        c.categories.append("")
        c.history.append(Int64(l.commits))
    return c^


def _router() raises -> Router:
    return _router_of(_cache())


def _router_of(var c: Cache) raises -> Router:
    var p = unsafe_alloc[Swap[Cache]](1)
    p.unsafe_write(Swap[Cache](c^))
    var pc = unsafe_alloc[Swap[CheckRun]](1)
    pc.unsafe_write(Swap[CheckRun](CheckRun()))
    var pm = unsafe_alloc[Swap[QueryModel]](1)
    pm.unsafe_write(Swap[QueryModel](QueryModel()))
    var pl = unsafe_alloc[Swap[LiveData]](1)
    pl.unsafe_write(Swap[LiveData](LiveData()))
    return console_router(Int(p), Int(pc), Int(pm), Int(pl))


def _get(r: Router, url: String) raises -> Response:
    return r.serve(Request("GET", url))


def _body(resp: Response) -> String:
    return String(StringSpan(unsafe_from_utf8=Span(resp.body)))


def _links(text: String) -> List[String]:
    """The site's URLs in `text` (`](https://mojourney.dev/...)` and the
    `JSON: https://...` notes), as paths."""
    var out = List[String]()
    var at = 0
    while True:
        var k = text.find(SITE_URL, at).or_else(-1)
        if k < 0:
            break
        var end = k + SITE_URL.byte_length()
        var b = text.as_bytes()
        while end < len(b) and b[end] != UInt8(ord(")")) and b[end] != UInt8(ord(" ")) and b[end] != UInt8(ord("\n")):
            end += 1
        var path = String(text[byte = k + SITE_URL.byte_length() : end])
        out.append(path if path.byte_length() > 0 else String("/"))
        at = end
    return out^


def _template(path: String) -> String:
    """`/repos/:owner/:name` as flare's OpenAPI template, `?q=` dropped."""
    var q = path.find("?").or_else(-1)
    var p = String(path[byte=:q]) if q >= 0 else path
    return p.replace(":owner", "{owner}").replace(":name", "{name}")


def test_llms_links_answer_200() raises:
    var r = _router()
    var resp = _get(r, "/llms.txt")
    assert_equal(resp.status, 200)
    var text = _body(resp)
    assert_true(text.startswith("# Mojourney\n\n> "))
    var links = _links(text)
    assert_true(len(links) >= 15, String(len(links)))
    for path in links:
        var got = _get(r, path)
        # /mcp is POST only (test_mcp).
        assert_equal(got.status, 405 if path == "/mcp" else 200, path)
    assert_true("/mcp" in links)
    assert_true("/repos/acme/tomlkit" in links)
    assert_true("/api/repos/acme/tomlkit" in links)


def test_how_has_the_numbers() raises:
    # From the Cache's measures: one mojo_embed run's rate (#124).
    var c = _cache()
    c.measures["mojo_embed/embed_texts_per_s"] = Measure("mojo_embed", 31, "embed_texts_per_s", 640.0, "texts/s", 1)
    var body = _body(_get(_router_of(c^), "/how"))
    assert_true("By the numbers" in body)
    assert_true("640 texts/s" in body)
    assert_true("/runs/31" in body)
    # Served before the first build too, without the cache's numbers.
    var cold = _get(_router_of(Cache()), "/how")
    assert_equal(cold.status, 200)
    assert_true("not measured yet" in _body(cold))


def test_every_route_listed() raises:
    var r = _router()
    var apis = List[String]()
    for p in api_pages():
        apis.append(_template(p.path))
    var listed = apis.copy()
    for p in site_pages():
        listed.append(_template(p.path))
        if p.json:
            assert_true(_template(p.json) in apis, p.json)
    var unlisted = _unlisted()
    var routed = List[String]()
    for i in range(r.route_count()):
        var t = r.route_openapi_template(i)
        routed.append(t)
        assert_true(t in listed or t in unlisted, String("route not in console_pages: ", t))
    for t in listed:
        assert_true(t in routed, String("listed but not routed: ", t))


def test_content_types() raises:
    var r = _router()
    var llms = _get(r, "/llms.txt")
    assert_equal(llms.headers.get("Content-Type"), "text/plain; charset=utf-8")
    assert_true("max-age" in llms.headers.get("Cache-Control"))
    var full = _get(r, "/llms-full.txt")
    assert_equal(full.status, 200)
    assert_equal(full.headers.get("Content-Type"), "text/plain; charset=utf-8")
    var map = _get(r, "/sitemap.xml")
    assert_equal(map.status, 200)
    assert_equal(map.headers.get("Content-Type"), "application/xml")
    assert_true("max-age" in map.headers.get("Cache-Control"))
    var robots = _get(r, "/robots.txt")
    assert_equal(robots.status, 200)
    assert_equal(robots.headers.get("Content-Type"), "text/plain; charset=utf-8")
    assert_true("Sitemap: https://mojourney.dev/sitemap.xml" in _body(robots))


def test_sitemap() raises:
    var r = _router()
    var s = _body(_get(r, "/sitemap.xml"))
    assert_true(s.startswith('<?xml version="1.0" encoding="UTF-8"?>'))
    assert_true("<loc>https://mojourney.dev/</loc>" in s)
    assert_true("<loc>https://mojourney.dev/how/optimizations</loc>" in s)
    assert_true("<loc>https://mojourney.dev/repos/acme/tomlkit</loc>" in s)
    assert_true("<loc>https://mojourney.dev/repos/acme/http</loc>" in s)
    assert_false(":owner" in s)
    # Every <loc> answers 200.
    var at = 0
    while True:
        var k = s.find("<loc>", at).or_else(-1)
        if k < 0:
            break
        var end = s.find("</loc>", k).or_else(-1)
        var path = String(s[byte = k + 5 + SITE_URL.byte_length() : end])
        assert_equal(_get(r, path if path else String("/")).status, 200, path)
        at = end


def test_llms_full() raises:
    var r = _router()
    var s = _body(_get(r, "/llms-full.txt"))
    assert_true("# The numbers" in s)
    assert_true("# How it works (https://mojourney.dev/how)" in s)
    assert_true("# Optimizations (https://mojourney.dev/how/optimizations)" in s)
    # The pages' text, not their markup.
    assert_false("<p" in s)
    assert_false("<script" in s)
    assert_true("Apache Iceberg" in s)


def test_meta_tags() raises:
    var r = _router()
    for p in site_pages():
        var path = p.path.replace(":owner/:name", "acme/tomlkit")
        var html = _body(_get(r, path))
        assert_true("<meta name=description content='" in html, path)
        if p.json:
            var alt = String(
                "<link rel=alternate type=application/json href='", p.json.replace(":owner/:name", "acme/tomlkit"), "'>"
            )
            assert_true(alt in html, path)
    var repo = _body(_get(r, "/repos/acme/tomlkit"))
    assert_true("content='acme/tomlkit: A TOML reader. 2,000 lines of Mojo in 10 files, Mojo 25.1" in repo)
    var search = _body(_get(r, "/search?q=toml"))
    assert_true("<link rel=alternate type=application/json href='/api/search?q=toml'>" in search)


def test_renamed_repo() raises:
    # A repo's old name redirects to its page under the current one, the
    # page says what it was called, and search finds it by either (#181).
    var r = _router()
    var page = _get(r, "/repos/old-owner/mojo-http")
    assert_equal(page.status, 301)
    assert_equal(page.headers.get("Location"), "/repos/acme/http")
    var api = _get(r, "/api/repos/Old-Owner/Mojo-HTTP")
    assert_equal(api.status, 301)
    assert_equal(api.headers.get("Location"), "/api/repos/acme/http")
    assert_equal(_get(r, "/repos/old-owner/nothing").status, 404)
    assert_true("formerly old-owner/mojo-http" in _body(_get(r, "/repos/acme/http")))
    assert_true('"aliases":["old-owner/mojo-http"]' in _body(_get(r, "/api/repos/acme/http")))
    assert_true("acme/http" in _body(_get(r, "/api/repos?q=old-owner")))
    assert_true("acme/http" in _body(_get(r, "/api/search?q=mojo-http")))
    assert_true("acme/http" in _body(_get(r, "/api/repos?q=acme/http")))


def test_api_repos_q_filters() raises:
    var r = _router()
    var all = _body(_get(r, "/api/repos"))
    assert_true("acme/tomlkit" in all and "acme/http" in all)
    var some = _body(_get(r, "/api/repos?q=toml"))
    assert_true("acme/tomlkit" in some)
    assert_false("acme/http" in some)
    assert_equal(some, _body(_get(r, "/api/search?q=toml")))
    # By topic and by description too.
    assert_true("acme/tomlkit" in _body(_get(r, "/api/repos?q=parser")))
    assert_true("acme/http" in _body(_get(r, "/api/repos?q=HTTP+for")))


def test_html_text() raises:
    var t = html_text(
        "<main><div class=wrap><h1>Title</h1><nav>tabs</nav><p>A <a href='/x'>link</a> &amp; <code>c</code>"
        "<span class=hq><button>?</button><span class=pop id=a>help</span></span>.</p>"
        "<ul><li>one</li><li>two&#8599;</li></ul><script>x()</script></div></main>"
    )
    assert_equal(t, "# Title\n\nA [link](https://mojourney.dev/x) & `c`.\n\n- one\n- two↗\n")


def test_url_encode() raises:
    assert_equal(url_encode("a b/c?&ü"), "a%20b%2Fc%3F%26%C3%BC")


comptime DAY_US = Int64(86_400_000_000)
comptime JAN_1 = 20454
"""2026-01-01 in days since 1970-01-01; 2026-02-01 is 20485, 2026-03-01 20513."""


def _pt(days: Int, lines: Int64) -> Point:
    return Point(
        Int64(days) * DAY_US,
        lines,
        String("0123456789abcdef0123456789abcdef01234567"),
        String(),
        String(),
        String(),
        String(),
    )


def _issue(number: Int64, kind: String, opened: Int, closed: Int, merged: Int = 0) -> IssueRow:
    return IssueRow(
        "acme/tomlkit",
        number,
        kind,
        "closed" if closed > 0 else "open",
        "t",
        List[String](),
        "a",
        0,
        Int64(opened) * DAY_US,
        Int64(opened) * DAY_US,
        Int64(closed) * DAY_US,
        Int64(merged) * DAY_US,
        0,
    )


def _with_history() raises -> Cache:
    """`_cache` with acme/tomlkit's 4 commits (Jan and Mar 2026) and three
    issues and pull requests read; acme/http has neither."""
    var c = _cache()
    var d = RepoData()
    d.pts = [_pt(JAN_1 + 4, 500), _pt(JAN_1 + 19, 900), _pt(JAN_1 + 60, 1500), _pt(JAN_1 + 68, 2000)]
    d.issues.add(_issue(1, "issue", JAN_1 + 2, JAN_1 + 40))
    d.issues.add(_issue(2, "pr", JAN_1 + 33, JAN_1 + 34, JAN_1 + 34))
    d.issues.add(_issue(3, "issue", JAN_1 + 62, 0))
    c.details["acme/tomlkit"] = d^
    return c^


def test_month_counts() raises:
    var t = List[List[Int64]]()
    t.append([Int64(JAN_1 + 3) * DAY_US, 0, Int64(JAN_1 + 61) * DAY_US])
    t.append([Int64(JAN_1 + 40) * DAY_US])
    var span = month_span(t)
    assert_equal(span.count(), 3)
    assert_equal(month_counts(t[0], span), [1, 0, 1])
    assert_equal(month_counts(t[1], span), [0, 1, 0])
    assert_equal(month_span(List[List[Int64]]()).count(), 0)
    assert_equal(chart_view("issues"), "issues")
    assert_equal(chart_view("nope"), "lines")


def test_repo_tabs() raises:
    # Lines of Mojo, Commits and Issues as tabs with their totals, Lines of
    # Mojo shown first, the others a link away (#202).
    var r = _router_of(_with_history())
    var page = _body(_get(r, "/repos/acme/tomlkit"))
    assert_true("Lines of Mojo <span class=mute>&middot; 2,000</span>" in page)
    assert_true("Commits <span class=mute>&middot; 4</span>" in page)
    assert_true("Issues <span class=mute>&middot; 3</span>" in page)
    assert_true("href='/repos/acme/tomlkit?chart=commits#over-time' aria-selected=false" in page)
    assert_true("<div id=chart-lines role=tabpanel aria-labelledby=tab-lines>" in page)
    assert_true("<div id=chart-commits role=tabpanel aria-labelledby=tab-commits hidden>" in page)
    assert_true("aria-label='commits over time'" in page)
    assert_true("4 commits, counted up by commit date" in page)
    assert_true("3 issues and pull requests opened (2 issues, 1 pull requests)" in page)
    assert_true("issues and pull requests together" in page)
    # Without JS, ?chart= picks the panel shown.
    var issues = _body(_get(r, "/repos/acme/tomlkit?chart=issues"))
    assert_true("<div id=chart-issues role=tabpanel aria-labelledby=tab-issues>" in issues)
    assert_true("<div id=chart-lines role=tabpanel aria-labelledby=tab-lines hidden>" in issues)
    assert_true("aria-controls='chart-issues'>Issues" in issues)
    assert_true("aria-selected=true aria-controls='chart-issues'" in issues)
    # Not read by mojo_issues: the empty state, not 0.
    var other = _body(_get(r, "/repos/acme/http?chart=issues"))
    assert_true("Issues <span class=mute>&middot; &ndash;</span>" in other)
    assert_true("No issues read yet" in other)
    assert_true("No commits read yet" in other)
    assert_false("Issues <span class=mute>&middot; 0" in other)


def test_gone_repo() raises:
    # GitHub no longer has acme/tomlkit: its page links nothing on GitHub,
    # each commit says so on hover, and the home page's tables mark it.
    var c = _with_history()
    c.libs[0].state = "gone"
    c.all.ov.repos = len(c.libs)
    c.all.starred = ["acme/tomlkit"]
    c.all.starred_stars = [12]
    c.all.starred_gain = [4]
    c.all.starred_forks = [3]
    c.all.starred_used_by = [1]
    c.all.active_repos = ["acme/tomlkit", "acme/http"]
    c.all.active_commits = [4, 1]
    c.all.active_lines = [10, 0]
    var r = _router_of(c^)
    var page = _body(_get(r, "/repos/acme/tomlkit"))
    assert_false("https://github.com/acme/tomlkit" in page)
    assert_true("GitHub says <strong>gone</strong>" in page)
    assert_true("<span class='mono gone' title='GitHub no longer has this repository" in page)
    var live = _body(_get(r, "/repos/acme/http"))
    assert_true("href='https://github.com/acme/http' rel=noopener>GitHub &#8599;</a>" in live)
    var home = _body(_get(r, "/"))
    var mark = "acme/tomlkit</a> <span class='chip gone' title='GitHub no longer has this repository"
    assert_true(home.count(mark) == 2, String(home.count(mark)))
    assert_true("acme/http</a></td>" in home)
    var lst = _body(_get(r, "/repos"))
    assert_true("acme/tomlkit</a> <span class='chip gone'" in lst)


def test_repo_json_over_time() raises:
    var r = _router_of(_with_history())
    var j = _body(_get(r, "/api/repos/acme/tomlkit"))
    assert_true(
        '"over_time":{"lines_of_mojo":2000,"commits":{"total":4,"months":['
        '{"month":"2026-01","commits":2,"cumulative":2},'
        '{"month":"2026-02","commits":0,"cumulative":2},'
        '{"month":"2026-03","commits":2,"cumulative":4}]},'
        '"issues":{"total":3,"counts":"issues and pull requests","months":['
        '{"month":"2026-01","opened":1,"closed":0,"cumulative_opened":1,"cumulative_closed":0},'
        '{"month":"2026-02","opened":1,"closed":2,"cumulative_opened":2,"cumulative_closed":2},'
        '{"month":"2026-03","opened":1,"closed":0,"cumulative_opened":3,"cumulative_closed":2}]}}'
        in j
    )
    var other = _body(_get(r, "/api/repos/acme/http"))
    assert_true('"over_time":{"lines_of_mojo":2000,"commits":{"total":4,"months":[]},"issues":null}' in other)


def test_ai_page() raises:
    var r = _router()
    var resp = _get(r, "/ai")
    assert_equal(resp.status, 200)
    var html = _body(resp)
    assert_true("claude mcp add --transport http mojourney https://mojourney.dev/mcp" in html)
    assert_true("dev.mojourney/census" in html)
    for t in ["search_repos", "list_repos", "get_repo", "similar_repos", "version_adoption", "overview", "get_more_tools"]:
        assert_true(String("<code>", t, "</code>") in html, t)
    assert_true("get_more_tools" in _body(_get(r, "/llms.txt")))
    assert_true("<a href='/ai'>Use with AI</a>" in _body(_get(r, "/")))
    assert_true("https://mojourney.dev/ai" in _body(_get(r, "/llms.txt")))


def test_registry_auth() raises:
    var resp = _get(_router(), "/.well-known/mcp-registry-auth")
    assert_equal(resp.status, 200)
    assert_true(_body(resp).startswith("v=MCPv1; k=ed25519; p="))
    assert_equal(resp.headers.get("Content-Type"), "text/plain; charset=utf-8")


def test_badges() raises:
    # Used by counts every dependent, the owner's own and through a fork too.
    var c = _cache()
    c.libs[0].used_by = ["acme/http", "beta/app", "gamma/tool"]
    c.libs[0].used_by_forks = ["gamma/tool"]
    c.libs[1].mojo_version = "1.3.0.dev2026111805"
    var r = _router_of(c^)
    var used = _get(r, "/badge/acme/tomlkit/used-by.svg")
    assert_equal(used.status, 200)
    assert_equal(used.headers.get("Content-Type"), "image/svg+xml; charset=utf-8")
    assert_equal(used.headers.get("Cache-Control"), BADGE_CACHE)
    assert_true(_body(used).startswith("<svg "))
    assert_true('aria-label="used by: 3 projects"' in _body(used))
    assert_true(BRAND_COLOR in _body(used))
    assert_equal(
        _body(_get(r, "/badge/acme/tomlkit/used-by.json")),
        '{"schemaVersion":1,"label":"used by","message":"3 projects","color":"b45309","cacheSeconds":3600}',
    )
    # None yet: grey, and still a badge.
    var none = _body(_get(r, "/badge/acme/http/used-by.svg"))
    assert_true('aria-label="used by: 0 projects"' in none)
    assert_false(BRAND_COLOR in none)
    assert_true('aria-label="mojo: 25.1"' in _body(_get(r, "/badge/acme/tomlkit/mojo.svg")))
    assert_true('"message":"1.3.0 nightly"' in _body(_get(r, "/badge/acme/http/mojo.json")))
    # An old name and another case find the repo.
    assert_true('"message":"1.3.0 nightly"' in _body(_get(r, "/badge/old-owner/mojo-http/mojo.json")))
    assert_true("3 projects" in _body(_get(r, "/badge/Acme/TomlKit/used-by.svg")))
    # A repo the census doesn't have: a 200 and an image, kept for less long.
    var missing = _get(r, "/badge/nobody/nothing/used-by.svg")
    assert_equal(missing.status, 200)
    assert_true('aria-label="used by: not indexed"' in _body(missing))
    assert_equal(missing.headers.get("Cache-Control"), MISSING_CACHE)
    # The ETag answers a revalidation with a 304.
    var tag = used.headers.get("ETag")
    assert_true(tag.startswith('W/"'))
    var again = Request("GET", "/badge/acme/tomlkit/used-by.svg")
    again.headers.set("If-None-Match", tag)
    var not_modified = r.serve(again)
    assert_equal(not_modified.status, 304)
    assert_equal(len(not_modified.body), 0)
    assert_equal(not_modified.headers.get("ETag"), tag)
    # Before the first build: no badge, and nothing to cache.
    var cold = _get(_router_of(Cache()), "/badge/acme/tomlkit/used-by.svg")
    assert_equal(cold.status, 503)
    assert_equal(cold.headers.get("Cache-Control"), "no-store")


def test_badge_text() raises:
    assert_equal(version_text("1.2.0"), "1.2.0")
    assert_equal(version_text("1.3.0.dev2026111805"), "1.3.0 nightly")
    assert_equal(version_text("0123456789012345678901234567890"), "012345678901234567890123")
    assert_equal(text_width("used by"), 70 + 57 + 66 + 69 + 39 + 69 + 65)
    var l = _lib("acme/x", "", List[String]())
    l.mojo_version = ""
    l.version_estimate = "1.2"
    assert_equal(version_badge(l).message, "~1.2")
    l.version_estimate = ""
    assert_equal(version_badge(l).message, "unknown")
    assert_equal(badge_svg(Badge("a<b", "1 & 2", "#555", True)).count("a&lt;b"), 4)


def test_repo_page_badges() raises:
    var c = _cache()
    c.libs[0].used_by = ["acme/http", "beta/app"]
    var r = _router_of(c^)
    var page = _body(_get(r, "/repos/acme/tomlkit"))
    assert_true("<p id=used-by>Used by 2 census repos, 1 from other owners: " in page)
    assert_true("(1 from other owners)" in page)
    assert_true("<h2 id=badges>Badges</h2>" in page)
    assert_true("<img src='/badge/acme/tomlkit/used-by.svg'" in page)
    assert_true(
        "[![Used by](https://mojourney.dev/badge/acme/tomlkit/used-by.svg)](https://mojourney.dev/repos/acme/tomlkit#used-by)"
        in page
    )
    assert_true("[![Mojo version](https://mojourney.dev/badge/acme/tomlkit/mojo.svg)](https://mojourney.dev/repos/acme/tomlkit)" in page)
    assert_true("<p id=used-by class=mute>No census repo depends on it yet.</p>" in _body(_get(r, "/repos/acme/http")))
    assert_true('"used_by_other_owners":1' in _body(_get(r, "/api/repos/acme/tomlkit")))


def test_most_stars() raises:
    var c = _cache()
    # The fixture's overview counts no repos, which the home page shows as "No repos yet".
    c.all.ov.repos = len(c.libs)
    c.all.starred = ["acme/tomlkit"]
    c.all.starred_stars = [12]
    c.all.starred_gain = [4]
    c.all.starred_forks = [3]
    c.all.starred_used_by = [1]
    var r = _router_of(c^)
    var home = _body(_get(r, "/"))
    var rising = home.find("<h2>Rising").or_else(-1)
    var k = home.find("'>Most stars</a>").or_else(-1)
    assert_true(rising > 0 and k > rising, String(rising, " ", k))
    assert_true(k < home.find("'>Most active</a>").or_else(-1))
    assert_true("<a class=repo href='/repos/acme/tomlkit'>acme/tomlkit</a></td><td class=num>12</td><td class=num><span class=up>+4</span></td>" in home)
    var j = _body(_get(r, "/api/overview"))
    assert_true('"most_starred":[{"repo":"acme/tomlkit","stars":12,"stars_30d":4,"forks":3,"used_by":1}]' in j)


def test_incidental_repos() raises:
    """An incidental repo is left out of the Repos table unless
    `?incidental=1`, and its own page and JSON still work and say so."""
    var c = _cache()
    var l = _lib("someone/exercises", "Exercises in 40 languages", List[String]())
    l.found_by = "push / push"
    l.mojo_lines = 2
    l.stars = 5663
    c.lines.append(l.mojo_lines)
    c.files.append(l.mojo_files)
    c.stars.append(l.stars)
    c.forks.append(l.forks)
    c.used_by.append(0)
    c.buckets.append("25.x")
    c.families.append("25.x")
    c.est_buckets.append("25.x")
    c.est_families.append("25.x")
    c.news.append(0)
    c.active.append(True)
    c.commits30.append(1)
    c.categories.append("")
    c.history.append(Int64(l.commits))
    c.libs.append(l^)
    c.incidental = [False, False, True]
    c.all.ov.repos = 2
    c.all.ov.incidental = 1
    var r = _router_of(c^)
    var page = _body(_get(r, "/repos?sort=stars"))
    assert_false("href='/repos/someone/exercises'" in page)
    assert_true("<strong>2 repos</strong> found in GH Archive." in page, page)
    assert_true(">1 incidental Mojo repo left out</a>" in page)
    assert_true("href='/repos?sort=stars&amp;incidental=1'" in page)
    var all = _body(_get(r, "/repos?sort=stars&incidental=1"))
    assert_true("<strong>3 repos</strong> found in GH Archive." in all)
    assert_true(">The incidental Mojo repos are included</a>" in all)
    var first = all.find("<a class=repo href='/repos/").or_else(-1)
    assert_true(first > 0 and String(all[byte=first:]).startswith("<a class=repo href='/repos/someone/exercises'"))
    # The column headers keep the choice.
    assert_true("href='/repos?sort=files&amp;incidental=1'" in all)
    var own = _body(_get(r, "/repos/someone/exercises"))
    assert_true("<b>Counted as incidental Mojo.</b> It entered the census only through a pushed commit" in own)
    assert_false("Counted as incidental Mojo" in _body(_get(r, "/repos/acme/tomlkit")))
    var j = _body(_get(r, "/api/repos"))
    assert_true('"repo":"someone/exercises"' in j)
    assert_true('"found_by":"push / push","incidental":true' in j)
    var home = _body(_get(r, "/"))
    assert_true(">1 incidental Mojo repo</a>." in home)
    assert_true('"incidental_repos_left_out":1' in _body(_get(r, "/api/overview")))


def test_weekly() raises:
    var r = _router()
    var archive = _get(r, "/weekly")
    assert_equal(archive.status, 200)
    var a = _body(archive)
    assert_true("href='/weekly/2026-W50'" in a)
    assert_true(a.find("2026-W50").or_else(-1) < a.find("2026-W49").or_else(-1))
    assert_true("Mojo gets a &lt;faster&gt; dict." in a)
    var one = _get(r, "/weekly/2026-W49")
    assert_equal(one.status, 200)
    assert_true("<p>A quiet week.</p>" in _body(one))
    # The oldest issue links to the newer one only; the newest to the older.
    assert_true("rel=next href='/weekly/2026-W50'>Dec 7 to Dec 13, 2026 →</a>" in _body(one))
    assert_false("rel=prev" in _body(one))
    var newest = _body(_get(r, "/weekly/2026-W50"))
    assert_true("rel=prev href='/weekly/2026-W49'>← Nov 30 to Dec 6, 2026</a>" in newest)
    assert_false("rel=next" in newest)
    # One year: no year heading.
    assert_false("<h2>2026</h2>" in a)
    # Kit's sign-up form, on the archive and on each issue.
    comptime KIT = "<form method=post action='https://app.kit.com/forms/10325499/subscriptions'>"
    assert_true(KIT in a)
    assert_true(KIT in _body(one))
    assert_true("name=email_address" in a)
    assert_false("kit.com/019f40afb4" in a)
    var missing = _get(r, "/weekly/2026-W01")
    assert_equal(missing.status, 404)
    assert_equal(missing.headers.get("Cache-Control"), "no-store")
    var feed = _get(r, "/weekly/feed.xml")
    assert_equal(feed.status, 200)
    assert_equal(feed.headers.get("Content-Type"), "application/rss+xml; charset=utf-8")
    var x = _body(feed)
    assert_true(x.startswith('<?xml version="1.0" encoding="UTF-8"?>\n<rss version="2.0"'))
    assert_true('<guid isPermaLink="false">this-week-in-mojo-2026-W50</guid>' in x)
    assert_true("<link>https://mojourney.dev/weekly/2026-W50</link>" in x)
    assert_true("<description>Mojo gets a &lt;faster&gt; dict.</description>" in x)
    # The HTML whole, a `]]>` in it split so the CDATA section holds.
    assert_true("<content:encoded><![CDATA[<p>Mojo gets a faster dict.</p>" in x)
    assert_true("<p>]]]]><![CDATA[> stays text</p>" in x)
    # 1_765_800_000_000_000 us is Mon, 15 Dec 2025 12:00:00 UTC.
    assert_true("<pubDate>Mon, 15 Dec 2025 12:00:00 +0000</pubDate>" in x)
    var s = _body(_get(r, "/sitemap.xml"))
    assert_true("<loc>https://mojourney.dev/weekly/2026-W50</loc>" in s)



def test_weekly_years() raises:
    var issues: List[WeeklyIssue] = [
        WeeklyIssue("2027-W01", 0, "This Week in Mojo: Dec 28 to Jan 3, 2027", "a", ""),
        WeeklyIssue("2026-W52", 0, "This Week in Mojo: Dec 21 to Dec 27, 2026", "b", ""),
        WeeklyIssue("2026-W51", 0, "This Week in Mojo: Dec 14 to Dec 20, 2026", "c", ""),
    ]
    var a = archive_body(issues)
    var y27 = a.find("<h2>2027</h2>").or_else(-1)
    var y26 = a.find("<h2>2026</h2>").or_else(-1)
    assert_true(y27 >= 0 and y26 > y27)
    assert_true(a.find("2026-W52").or_else(-1) > y26)
    assert_equal(a.count("<ul>"), 2)
    assert_equal(a.count("</ul>"), 2)
    var middle = issue_body(issues, 1)
    assert_true("rel=prev href='/weekly/2026-W51'" in middle)
    assert_true("rel=next href='/weekly/2027-W01'" in middle)


def test_home_weekly_teaser() raises:
    """The home page links to the latest issue, even before any repo."""
    var r = _router_of(_cache())
    var home = _body(_get(r, "/"))
    assert_true(
        "<a class=twim href='/weekly/2026-W50'><b>This Week in Mojo</b><span>Dec 7 to Dec 13, 2026</span>"
        "<small>Mojo gets a &lt;faster&gt; dict.</small>" in home,
        home,
    )
    assert_false("/weekly/2026-W49" in home)
    var c = _cache()
    c.weekly.clear()
    assert_false("class=twim" in _body(_get(_router_of(c^), "/")))


def test_growth_range() raises:
    assert_equal(range_start(30, "3m"), 27)
    assert_equal(range_start(30, "12m"), 18)
    assert_equal(range_start(30, "all"), 0)
    assert_equal(range_start(5, "12m"), 0)
    assert_equal(home_url(False, "12m"), "/")
    assert_equal(home_url(True, "12m"), "/?estimate=1")
    assert_equal(home_url(False, "3m", "#growth"), "/?range=3m#growth")
    assert_equal(home_url(True, "all"), "/?estimate=1&range=all")
    assert_equal(home_url(False, "12m", "#growth", True), "/?forge=1#growth")
    # Twenty months of growth, 2024-01 to 2025-08.
    var c = _cache()
    c.all.ov.repos = len(c.libs)
    for k in range(20):
        var y = 2024 + k // 12
        var mo = k % 12 + 1
        c.all.ov.months.append(String(y, "-", "0" if mo < 10 else "", mo))
        var v = Int64(k + 1)
        c.all.ov.lines_series.append(v)
        c.all.ov.repos_series.append(v)
        c.all.ov.commits_series.append(v)
        c.all.ov.tool_none.append(v)
        c.all.ov.tool_magic.append(v)
        c.all.ov.tool_pixi.append(v)
        c.all.ov.tool_bazel.append(v)
        c.all.ov.tool_python.append(v)
    var r = _router_of(c^)
    # By default, the last 12 months: 2024-09 and on.
    var home = _body(_get(r, "/"))
    # What the census is and its coverage are in the title's help, not above
    # the charts.
    assert_true("<h1>Mojourney: the Mojo ecosystem census<span class=hq>" in home)
    assert_true("not affiliated with Modular.<br><br><b>Coverage:</b> git histories read for " in home)
    assert_false("<p class=lead>" in home or "<p class=cov>" in home)
    # Growth comes first, then the rankings, then the versions.
    var growth = home.find("<h2 id=growth>Growth").or_else(-1)
    var rising = home.find("<h2>Rising").or_else(-1)
    var versions = home.find("<h2 id=versions>Repos by Mojo version").or_else(-1)
    assert_true(growth > 0 and rising > growth and versions > rising)
    assert_true("href='/?range=3m#growth'>Last 3 months</a>" in home)
    assert_true("href='/#growth' aria-current=true>Last 12 months</a>" in home)
    assert_true("2024-09 to 2025-08" in home and not "2024-08" in home)
    # The estimate toggle keeps the range.
    assert_true("href='/?estimate=1&amp;range=all#versions'>Add an estimate" in _body(_get(r, "/?range=all")))
    var all = _body(_get(r, "/?range=all"))
    assert_true("2024-01 to 2025-08" in all and "aria-current=true>All</a>" in all)
    var three = _body(_get(r, "/?range=3m"))
    assert_true("2025-06 to 2025-08" in three and not "2025-05" in three)
    # An unknown range is the default.
    assert_true("aria-current=true>Last 12 months</a>" in _body(_get(r, "/?range=5y")))


def _forge_package(package: String, day: Int64) -> ForgePackage:
    return ForgePackage(package, day, 0, "1.3.3", "acme/http", "", 0, 0)


def test_forge_packages() raises:
    """A repo's packages on mojo-forge are linked from its page and in its
    JSON, and the home page counts the channel's per day."""
    var c = _cache()
    c.all.ov.repos = len(c.libs)
    c.all.ov.months = ["2026-11", "2026-12"]
    for _ in range(2):
        c.all.ov.lines_series.append(1)
        c.all.ov.repos_series.append(1)
        c.all.ov.commits_series.append(1)
        c.all.ov.tool_none.append(1)
        c.all.ov.tool_magic.append(1)
        c.all.ov.tool_pixi.append(1)
        c.all.ov.tool_bazel.append(1)
        c.all.ov.tool_python.append(1)
    # 2026-12-27 and the day after.
    c.forge = summarize_forge([
        _forge_package("acme-http", 20_814), _forge_package("acme-http", 20_815), _forge_package("acme-ws", 20_815),
    ])
    c.details["acme/http"] = RepoData()
    c.details["acme/http"].forge = c.forge.latest.copy()
    var r = _router_of(c^)
    var page = _body(_get(r, "/repos/acme/http"))
    assert_true(
        "mojo-forge: <a href='https://prefix.dev/channels/mojo-forge/packages/acme-http' rel=noopener>acme-http 1.3.3 &#8599;</a>, "
        "<a href='https://prefix.dev/channels/mojo-forge/packages/acme-ws' rel=noopener>" in page
    )
    assert_false("mojo-forge" in _body(_get(r, "/repos/acme/tomlkit")))
    assert_true(
        '"forge_packages":[{"name":"acme-http","version":"1.3.3",'
        '"url":"https://prefix.dev/channels/mojo-forge/packages/acme-http"},' in _body(_get(r, "/api/repos/acme/http"))
    )
    assert_true('"forge_packages":[]' in _body(_get(r, "/api/repos/acme/tomlkit")))
    var home = _body(_get(r, "/"))
    assert_true("Packages on mojo-forge, 12-27 to 12-28" in home)
    assert_true("</i>Packages <b>2</b>" in home)
    # The card links to the channel; the others link nowhere.
    var card = String(
        "<div class='card to'><h3><a href='https://prefix.dev/channels/mojo-forge' rel=noopener>"
        "Packages on mojo-forge &#8599;</a>"
    )
    assert_equal(home.count("class='card to'"), 1)
    assert_true(home.find(card).value() < home.find("<h3>Lines of Mojo").value())
    assert_false("first uploaded" in home)
    # Before mojo_forge has run there is neither.
    var before = _cache()
    before.all.ov.repos = len(before.libs)
    assert_false("mojo-forge" in _body(_get(_router_of(before^), "/")))


def test_forge_scope() raises:
    """`?forge=1` keeps the home page, Repos, Search and their JSON to the
    repos that publish on mojo-forge, and every link keeps the scope."""
    var c = _cache()
    c.all.ov.repos = 2
    c.all.starred = ["acme/tomlkit", "acme/http"]
    c.all.starred_stars = [12, 12]
    c.all.starred_gain = [0, 0]
    c.all.starred_forks = [3, 3]
    c.all.starred_used_by = [0, 0]
    c.on_forge.ov.repos = 1
    c.on_forge.ov.commits = 77
    c.on_forge.ov.buckets = ["25.x"]
    c.on_forge.ov.bucket_repos = [1]
    c.on_forge.ov.bucket_active = [1]
    c.on_forge.starred = ["acme/http"]
    c.on_forge.starred_stars = [12]
    c.on_forge.starred_gain = [0]
    c.on_forge.starred_forks = [3]
    c.on_forge.starred_used_by = [0]
    c.forged = [False, True]
    # Incidental, which only matters for the repos that aren't on mojo-forge.
    c.incidental = [False, True]
    var ws = _forge_package("sockets", 20_815)
    ws.summary = "WebSockets <fast>"
    ws.published_at = 20_815 * 86_400_000_000
    var stray = _forge_package("stray", 20_815)
    stray.repo = "nobody/knows"
    stray.published_at = 20_814 * 86_400_000_000
    c.forge = summarize_forge([ws^, stray^])
    c.details["acme/http"] = RepoData()
    c.details["acme/http"].forge.append(c.forge.latest[0].copy())
    var r = _router_of(c^)

    var home = _body(_get(r, "/?forge=1&range=all"))
    assert_true("<title>Mojo Forge · Mojourney</title>" in home)
    assert_true("<h1>Mojo Forge<" in home and "<b>Commits</b><span>77</span>" in home)
    assert_false("acme/tomlkit" in home)
    assert_true("<a href='/repos/acme/http'>acme/http</a></td><td class=soft>WebSockets &lt;fast&gt;</td>" in home)
    # Newest first; a package of a repo the census doesn't have isn't linked.
    assert_true(home.find("packages/sockets").value() < home.find("packages/stray").value())
    assert_true("<td>nobody/knows</td>" in home and "publish 1 of the packages" in home)
    assert_true("href='/repos?sort=stars&amp;forge=1'>Most stars</a>" in home)
    assert_true("href='/repos?version=25.x&amp;forge=1'" in home)
    # The switch goes to the same page over every repo; search keeps the scope.
    assert_true("<a href='/?range=all'>All Mojo</a><a aria-current=true" in home)
    assert_true("<input type=hidden name=forge value=1>" in home)
    var all = _body(_get(r, "/?range=all"))
    assert_true("acme/tomlkit" in all and "<a aria-current=true>All Mojo</a><a href='/?range=all&amp;forge=1'" in all)
    assert_false("name=forge" in all or "Latest packages" in all)

    var repos = _body(_get(r, "/repos?forge=1&sort=stars"))
    assert_true("<strong>1 repo</strong> that publishes on mojo-forge." in repos and "'/repos/acme/http'" in repos)
    assert_false("acme/tomlkit" in repos or "ncidental" in repos)
    assert_true(">sockets</a> <span class=mute>1.3.3</span>" in repos)
    assert_true("href='/repos?sort=files&amp;forge=1'" in repos and "<a href='/repos?sort=stars'>All Mojo</a>" in repos)
    assert_false(">sockets</a>" in _body(_get(r, "/repos")))

    # By a package's name, which isn't in the repo's; and nothing else's.
    var found = _body(_get(r, "/search?q=sockets&forge=1"))
    assert_true("'/repos/acme/http'" in found and "<a href='/search?q=sockets'>All Mojo</a>" in found)
    var none = _body(_get(r, "/search?q=toml&forge=1"))
    assert_true("No repos match" in none and "<a href='/search?q=toml'>Search every Mojo repo</a>" in none)
    assert_true("'/repos/acme/tomlkit'" in _body(_get(r, "/search?q=toml")))

    assert_true('{"scope":"mojo-forge","as_of"' in _body(_get(r, "/api/overview?forge=1")))
    assert_true('{"scope":"all","as_of"' in _body(_get(r, "/api/overview")))
    for path in ["/api/repos?forge=1", "/api/search?q=acme&forge=1"]:
        var j = _body(_get(r, String(path)))
        assert_true('"repo":"acme/http"' in j and not '"repo":"acme/tomlkit"' in j)
        assert_true(
            '"forge_packages":[{"name":"sockets","version":"1.3.3",'
            '"url":"https://prefix.dev/channels/mojo-forge/packages/sockets"}]' in j, j
        )
    # Every repo's row has them, and `limit` keeps the first ones.
    for path in ["/api/repos", "/api/search?q=acme", "/api/search?q=acme&limit=0", "/api/search?q=acme&limit=x"]:
        var j = _body(_get(r, String(path)))
        assert_equal(j.count('"forge_packages":['), 2)
        assert_equal(j.count('"forge_packages":[]'), 1)
    assert_equal(_body(_get(r, "/api/search?q=acme&limit=1")).count('"repo":"acme/'), 1)
    # Nothing on mojo-forge yet.
    assert_true("No packages yet" in _body(_get(_router(), "/?forge=1")))


def test_moved_links() raises:
    """A stored issue's link to the MAX changelog's old address is served
    with the new one; other links stay."""
    assert_equal(
        current_links(
            '<a href="https://max.modular.com/nightly-changelog/">changelog</a>'
            ' <a href="https://mojolang.org/releases/nightly/">changelog</a>'
        ),
        '<a href="https://max.modular.com/releases/nightly/">changelog</a>'
        ' <a href="https://mojolang.org/releases/nightly/">changelog</a>',
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
