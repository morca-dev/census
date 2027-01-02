"""This Week in Mojo on the console: `/weekly` lists the issues, newest
first (under a heading per year once they span more than one),
`/weekly/<week>` shows one with links to the issues either side, and `/weekly/feed.xml` is the RSS feed
Kit reads to make each new issue a draft broadcast. The issues are the
cache's (`weekly_issues.read_issues`), read when it rebuilds, which a new
snapshot of `digest.issues` sets off (`model.read_sources`).
"""

from flare.http import Handler, Request, Response, html_escape

from jscan import micros_to_iso
from swap import Swap
from weekly_issues import WeeklyIssue

from console_cache import Cache
from console_layout import EDGE_CACHE, SITE_URL, _empty, _page

comptime FEED_ITEMS = 20
"""How many issues the feed holds, newest first."""
comptime FEED_PATH = "/weekly/feed.xml"
comptime KIT_FORM = "10325499"
"""The Kit form behind the newsletter's sign-up (this-week-in-mojo.kit.com).
The page posts to it directly, as a plain HTML form styled like the site,
rather than through Kit's embed script and styles; Kit then sends the
confirmation email. Public, not a secret."""
enum WeeklyRoute:
    """Which /weekly route a `WeeklySite` serves."""

    case archive
    """`/weekly`, every issue."""
    case one
    """`/weekly/:week`, one issue."""
    case feed
    """`/weekly/feed.xml`."""


def _rfc822(micros: Int64) -> String:
    """`Mon, 14 Dec 2026 15:02:11 +0000`, as RSS dates are written."""
    var iso = micros_to_iso(micros)  # 2026-12-14T15:02:11.000000Z
    var days = Int(micros // 86_400_000_000)
    # 1970-01-01 was a Thursday.
    var dow = (days + 4) % 7
    var names: List[String] = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    var months: List[String] = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]
    var m = 0
    for b in iso[byte=5:7].as_bytes():
        m = m * 10 + Int(b) - ord("0")
    return String(
        names[dow], ", ", iso[byte=8:10], " ", months[m - 1], " ", iso[byte=0:4], " ",
        iso[byte=11:19], " +0000",
    )


def _xml(s: String) -> String:
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;")


def _cdata(s: String) -> String:
    """`s` in a CDATA section, a `]]>` in it split across two."""
    return String("<![CDATA[", s.replace("]]>", "]]]]><![CDATA[>"), "]]>")


def feed_xml(issues: List[WeeklyIssue]) -> String:
    """The RSS 2.0 feed: the newest `FEED_ITEMS` issues, each with its full
    HTML in `content:encoded` (Kit's `{{ post.content }}`), its intro as
    the description and its week as the guid, so an issue redone keeps its
    item."""
    var out = String(
        '<?xml version="1.0" encoding="UTF-8"?>\n',
        '<rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"',
        ' xmlns:atom="http://www.w3.org/2005/Atom">\n<channel>\n',
        "<title>This Week in Mojo</title>\n",
        "<link>", SITE_URL, "/weekly</link>\n",
        '<atom:link href="', SITE_URL, FEED_PATH, '" rel="self" type="application/rss+xml"/>\n',
        "<description>What changed in Mojo and MAX each week, and what the Mojo ecosystem",
        " shipped, from Mojourney's census.</description>\n",
        "<language>en</language>\n",
    )
    if len(issues) > 0:
        out.write("<lastBuildDate>", _rfc822(issues[0].created_at), "</lastBuildDate>\n")
    for i in range(min(len(issues), FEED_ITEMS)):
        ref w = issues[i]
        var url = String(SITE_URL, "/weekly/", w.week)
        out.write(
            "<item>\n<title>", _xml(w.title), "</title>\n",
            "<link>", url, "</link>\n",
            '<guid isPermaLink="false">this-week-in-mojo-', w.week, "</guid>\n",
            "<pubDate>", _rfc822(w.created_at), "</pubDate>\n",
            "<description>", _xml(w.summary), "</description>\n",
            "<content:encoded>", _cdata(w.html), "</content:encoded>\n",
            "</item>\n",
        )
    out += "</channel>\n</rss>\n"
    return out^


def signup_form() -> String:
    """The newsletter's sign-up: an email box posting to `KIT_FORM`."""
    return String(
        "<div class=signup><h2>Get it by email</h2>",
        "<p class=mute>Every Monday morning, free. Kit sends a confirmation email first;",
        " unsubscribe from any issue.</p>",
        "<form method=post action='https://app.kit.com/forms/", KIT_FORM, "/subscriptions'>",
        "<input type=email name=email_address required placeholder='you@example.com'",
        " aria-label='Email address' autocomplete=email>",
        "<button type=submit>Subscribe</button></form></div>",
    )


def _feed_link() -> String:
    return String(
        "<p class=mute>Follow it by <a href='", FEED_PATH, "'>RSS</a>.</p>"
    )


def archive_body(issues: List[WeeklyIssue]) -> String:
    var h = String(
        "<div class=prose><h1>This Week in Mojo</h1>",
        "<p class=lead>Each week, what changed in Mojo and MAX in modular/modular, and what the",
        " Mojo ecosystem shipped: new libraries, rising ones, releases and packages on mojo-forge,",
        " from the census.</p>",
        signup_form(),
        _feed_link(),
        "<p class=editor-link hidden><a href='/editor/weekly'>Issue</a> · <a href='/editor/spotlights'>Spotlight queue</a> · <a href='/editor/blogs'>Blogs</a></p>",
    )
    if len(issues) == 0:
        h += "<p>No issue yet.</p>"
    else:
        # A heading per year, once the issues span more than one.
        var years = _year(issues[0].week) != _year(issues[len(issues) - 1].week)
        var year = String()
        for ref w in issues:
            if years and _year(w.week) != year:
                if year:
                    h += "</ul>"
                year = _year(w.week)
                h.write("<h2>", year, "</h2>")
                h += "<ul>"
            elif not year:
                year = _year(w.week)
                h += "<ul>"
            h.write(
                "<li><a href='/weekly/", w.week, "'>", html_escape(w.title), "</a><br><span class=mute>",
                html_escape(w.summary), "</span></li>",
            )
        h += "</ul>"
    h += "</div>"
    return h^


def _year(week: String) -> String:
    """`2026` of `2026-W49`."""
    return String(week[byte=:4])


def _dates(title: String) -> String:
    """`Nov 30 to Dec 6, 2026` of an issue's title, for a link to it."""
    comptime PREFIX = "This Week in Mojo: "
    if title.startswith(PREFIX):
        return String(title[byte = PREFIX.byte_length() :])
    return title


def weekly_teaser(issues: List[WeeklyIssue]) -> String:
    """The home page's card for the latest issue (`issues` newest first):
    its dates and summary, the whole card a link to it; empty before the
    first issue."""
    if len(issues) == 0:
        return String()
    ref w = issues[0]
    return String(
        "<a class=twim href='/weekly/", w.week, "'><b>This Week in Mojo</b><span>",
        html_escape(_dates(w.title)), "</span><small>", html_escape(w.summary),
        "</small><em>Read the issue &rarr;</em></a>",
    )


def _issue_nav(issues: List[WeeklyIssue], i: Int) -> String:
    """Links to the issue before and after `issues[i]` (newest first)."""
    if len(issues) < 2:
        return String()
    var h = String("<nav class=issue-nav aria-label='Other issues'>")
    if i + 1 < len(issues):
        ref older = issues[i + 1]
        h.write(
            "<a class=older rel=prev href='/weekly/", older.week, "'>← ", html_escape(_dates(older.title)), "</a>",
        )
    else:
        h += "<span></span>"
    if i > 0:
        ref newer = issues[i - 1]
        h.write(
            "<a class=newer rel=next href='/weekly/", newer.week, "'>", html_escape(_dates(newer.title)), " →</a>",
        )
    h += "</nav>"
    return h^


def issue_body(issues: List[WeeklyIssue], i: Int) -> String:
    """`issues[i]` (newest first), with links to the issues either side."""
    ref w = issues[i]
    return String(
        "<div class=prose><p class=mute><a href='/weekly'>This Week in Mojo</a> · ", w.week, "</p>",
        "<h1>", html_escape(w.title), "</h1>",
        w.html,
        _issue_nav(issues, i),
        signup_form(),
        _feed_link(),
        "</div>",
    )


def weekly_page(req: Request, c: Cache) raises -> Response:
    """`/weekly`."""
    return _page(
        "This Week in Mojo", archive_body(c.weekly), "weekly",
        description="This Week in Mojo: what changed in Mojo and MAX each week, and what the Mojo ecosystem shipped.",
    )


def weekly_issue_page(req: Request, c: Cache) raises -> Response:
    """`/weekly/<week>`, or a 404."""
    var week = String(req.param("week"))
    for i in range(len(c.weekly)):
        ref w = c.weekly[i]
        if w.week == week:
            return _page(String(w.title), issue_body(c.weekly, i), "weekly", description=w.summary)
    var resp = _page("Not found", _empty("No such issue", "There is no issue of This Week in Mojo for that week."), "weekly")
    resp.status = 404
    resp.reason = "Not Found"
    return resp^


def weekly_feed(c: Cache) raises -> Response:
    """`/weekly/feed.xml`."""
    var resp = Response(status=200, reason="OK", body=List[UInt8](feed_xml(c.weekly).as_bytes()))
    resp.headers.set("Content-Type", "application/rss+xml; charset=utf-8")
    return resp^


@fieldwise_init
struct WeeklySite(Copyable, Handler):
    """One of the three /weekly routes, with the shared `Swap` of `Cache`s."""

    var cache: Int
    """The address of the `Swap[Cache]`, which lives as long as the process."""
    var kind: WeeklyRoute

    def serve(self, req: Request) raises -> Response:
        ref sw = Pointer[Swap[Cache], MutUnsafeUntrackedOrigin](unsafe_from_address=self.cache)[]
        var held = sw.get()
        ref c = held[]
        if not c.ready:
            var cold = Response(status=503, reason="Service Unavailable", body=List[UInt8]())
            cold.headers.set("Retry-After", "5")
            cold.headers.set("Cache-Control", "no-store")
            return cold^
        var resp: Response
        match self.kind:
            case .feed:
                resp = weekly_feed(c)
            case .one:
                resp = weekly_issue_page(req, c)
            case .archive:
                resp = weekly_page(req, c)
        resp.headers.set("Cache-Control", EDGE_CACHE if resp.status == 200 else "no-store")
        return resp^
