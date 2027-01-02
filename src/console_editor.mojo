"""The console's editor pages, for This Week in Mojo. The issue's own
text: `/editor/weekly/<week>`, Markdown around placeholders that
weekly_digest fills in with the week's sections (`issue_text`);
`/editor/weekly` goes to the week to work on. Its preview has the sections
weekly_preview made in the night (`sections`), each of which can be taken
into the text ("Make it mine"), and once the issue is out "Publish again"
starts weekly_publish as the editor, through the morca UI. Its Spotlight:
`/editor/spotlights` (the queue, by priority) and
`/editor/spotlight/<owner>/<name>` (one library's text: draft it with GLM
5.3, edit it, save it to the queue with a priority). weekly_digest's
spotlight step takes the queued entry with the highest priority
(`spotlight_queue`). And for its Blogs section, `/editor/blogs`: the
feeds blog_feeds reads (add, pause, resume, remove) and the recent posts,
each of which can be hidden from the issue (`blog_list`).

Who may use them: the morca UI's users. `/editor/login` sends the name and
password to the stack's morca UI (`/api/login`, `fetch.morca_ui`), which
checks them (and limits failed tries) and answers with an API token; the
console keeps it, with the name, in the cookie `census_editor` (HttpOnly,
Secure off localhost, SameSite=Strict, path /editor) and asks the UI
whether it is still good on every request (`/api/system` with it as a
bearer token). Logging out revokes it. A second cookie,
`census_editor_hint`, only says someone logged in here, so the public,
edge-cached pages can show their editor links with a line of script; it
grants nothing.

A form's `POST` is refused unless its `Origin` is this site's. Every
answer here is `private, no-store`, so Cloudflare keeps none.

Drafting asks the model for a minute or so, longer than a request may
hold the console's one server thread, so a draft is a job for the
`draft_worker` thread (`DraftJobs`): the page shows it pending and
reloads until it is ready. A draft isn't saved until the editor saves it.
"""

from std.memory import Pointer
from std.time import sleep

from flare.http import Handler, Request, Response, html_escape, redirect
from morca import Week
from morca.civil import now
from threads import Mutex, OpaquePtr

from cols import col, i64_at, str_at
from console_cache import Cache
from console_layout import _page
from fetch import morca_ui
from draft import week_words
from issue import markdown_html
from issue_text import (
    IssueText,
    default_text,
    fill,
    left_out,
    load_text,
    make_mine,
    placeholder_of,
    placeholders,
    problems,
    remove_text,
    save_text,
    valid_week,
    week_at,
    week_start,
)
from jscan import Range, field, micros_to_iso, text
from lake import json_quote, try_load
from model import gone_from_github
from readme import readme
from search import url_decode
from sections import ISSUE, read_sections
from spotlight import WeekData, clean_text, is_used, material, spotlight_markdown, words, write_spotlight
from spotlight_queue import Queued, load, load_all, queue_root, remove, save, valid_repo
from blog_list import load_feeds, load_hidden, save_feeds, save_hidden
from blogs import Feed, FeedCheck, Post, feed_checks, one_line, post_rows, web_link
from swap import Swap

comptime COOKIE = "census_editor"
comptime HINT = "census_editor_hint"
comptime DAYS = 30
comptime NO_STORE = "private, no-store"


enum EditorRoute:
    """Which /editor route an `EditorSite` serves."""

    case login_form
    """`GET /editor/login`."""
    case login
    """`POST /editor/login`."""
    case logout
    """`POST /editor/logout`."""
    case queue
    """`GET /editor/spotlights`."""
    case queue_post
    """`POST /editor/spotlights`."""
    case edit
    """`GET /editor/spotlight/:owner/:name`."""
    case edit_post
    """`POST /editor/spotlight/:owner/:name`."""
    case add
    """`GET /editor/spotlight?repo=`."""
    case blogs
    """`GET /editor/blogs`."""
    case blogs_post
    """`POST /editor/blogs`."""
    case issue
    """`GET /editor/weekly`: to the week to work on."""
    case issue_edit
    """`GET /editor/weekly/:week`."""
    case issue_post
    """`POST /editor/weekly/:week`."""


comptime RECENT_POSTS = 60
"""Posts listed on /editor/blogs, newest first."""

comptime EDITOR_CSS = (
    "<style>.ed table{width:100%;border-collapse:collapse;margin:12px 0}"
    ".ed td,.ed th{padding:6px 8px;border-bottom:1px solid var(--border);text-align:left;vertical-align:top}"
    ".ed input[type=number]{width:5em}.ed textarea{width:100%;min-height:16em;font:inherit;padding:8px}"
    ".ed textarea.issue{min-height:32em;font:14px/1.6 var(--mono)}"
    ".ed .row{display:flex;gap:10px;align-items:center;flex-wrap:wrap;margin:10px 0}"
    ".ed button{font:inherit;padding:6px 12px;cursor:pointer}"
    ".ed .note{color:var(--muted)}.ed .preview{border:1px solid var(--border);padding:4px 16px;margin:16px 0}"
    ".ed .msg{padding:8px 12px;border:1px solid var(--border);margin:12px 0}</style>"
)


# ── who it is ────────────────────────────────────────────────────────────────


def cookie(req: Request, name: String) -> String:
    """A cookie the request sent, or empty."""
    for part in req.headers.get("Cookie").split(";"):
        var kv = String(part.strip())
        var eq = kv.find("=").or_else(-1)
        if eq > 0 and kv[byte=:eq] == name:
            return String(kv[byte = eq + 1 :])
    return ""


@fieldwise_init
struct Editor(Copyable, Movable):
    var name: String
    var token: String


def _split(v: String) -> Editor:
    """`name:token`, as the cookie holds them."""
    var k = v.find(":").or_else(-1)
    if k <= 0:
        return Editor(String(), String())
    return Editor(String(v[byte=:k]), String(v[byte = k + 1 :]))


def editor_of(req: Request) raises -> Optional[Editor]:
    """The logged-in editor, if the cookie's token is one the morca UI
    still takes."""
    var e = _split(cookie(req, COOKIE))
    if not e.name or not e.token:
        return None
    var r = morca_ui("GET", "/api/system", token=e.token)
    if r.status == 200:
        return e^
    if r.status == 401 or r.status == 403:
        return None
    raise Error("the morca UI answered HTTP ", r.status, " to a token check")


def _local(req: Request) -> Bool:
    var host = req.headers.get("Host")
    return host.startswith("localhost") or host.startswith("127.0.0.1")


def _cookies(req: Request, value: String, max_age: Int) -> Tuple[String, String]:
    var secure = String("") if _local(req) else String("; Secure")
    return (
        String(COOKIE, "=", value, "; Path=/editor; HttpOnly; SameSite=Strict; Max-Age=", max_age, secure),
        String(HINT, "=", "1" if max_age > 0 else "", "; Path=/; SameSite=Lax; Max-Age=", max_age, secure),
    )


def same_origin(req: Request) -> Bool:
    """Whether a `POST` came from this site's own page."""
    var origin = String(req.headers.get("Origin").strip())
    if not origin:
        return False
    var k = origin.find("://").or_else(-1)
    if k < 0:
        return False
    return String(origin[byte = k + 3 :]) == req.headers.get("Host")


def form(req: Request) -> Dict[String, String]:
    """An `application/x-www-form-urlencoded` body."""
    var out = Dict[String, String]()
    var body = String(StringSpan(unsafe_from_utf8=Span(req.body)))
    for part in body.split("&"):
        var kv = String(part)
        if not kv:
            continue
        var eq = kv.find("=").or_else(-1)
        if eq < 0:
            out[url_decode(kv)] = String()
        else:
            out[url_decode(String(kv[byte=:eq]))] = url_decode(String(kv[byte = eq + 1 :]))
    return out^


def safe_next(n: String) -> String:
    """Where to go after logging in: an editor page, else the queue."""
    if n.startswith("/editor/") and "//" not in n and "\\" not in n:
        return n
    return "/editor/spotlights"


# ── what a page shows ────────────────────────────────────────────────────────


@fieldwise_init
struct Past(Copyable, Movable):
    """A week's spotlight in `digest.spotlights`."""

    var week: String
    var repo: String
    var markdown: String
    var source: String
    var at: Int64


def past_spotlights() raises -> List[Past]:
    """Each week's spotlight (its newest `ok` row), newest week first."""
    var by_week = Dict[String, Past]()
    var t = try_load("digest", "spotlights")
    if not t or not t.value().metadata.has_current_snapshot:
        return List[Past]()
    for b in t.value().scan().select(["week", "created_at", "status", "repo", "markdown", "source"]).to_batches():
        var iw = col(b, "week")
        var iat = col(b, "created_at")
        var ist = col(b, "status")
        var irepo = col(b, "repo")
        var imd = col(b, "markdown")
        var isrc = col(b, "source")
        for r in range(b.num_rows):
            if str_at(b.column(ist), r) != "ok":
                continue
            var w = str_at(b.column(iw), r)
            var at = i64_at(b.column(iat), r)
            if w in by_week and by_week[w].at >= at:
                continue
            by_week[w] = Past(w, str_at(b.column(irepo), r), str_at(b.column(imd), r), str_at(b.column(isrc), r), at)
    var out = List[Past]()
    for e in by_week.items():
        out.append(e.value.copy())
    for i in range(1, len(out)):
        var j = i
        while j > 0 and out[j - 1].week < out[j].week:
            out.swap_elements(j - 1, j)
            j -= 1
    return out^


def section_text(md: String) -> String:
    """The paragraphs of a spotlight section (`spotlight_markdown`): what
    is between its heading and its line of links."""
    var start = md.find("\n\n").or_else(-1)
    var end = md.rfind("\n\n[").or_else(-1)
    if start < 0 or end <= start:
        return String(md.strip())
    return String(md[byte = start + 2 : end].strip())


def used_week(past: List[Past], repo: String) -> String:
    for ref p in past:
        if p.repo.lower() == repo.lower():
            return p.week
    return String()


def _day(secs: Int64) -> String:
    return String(micros_to_iso(secs * 1_000_000)[byte=0:16].replace("T", " "), " UTC")


def _library(c: Cache, repo: String) -> String:
    """`repo`'s name in the census (any case, or a name it had), or ""."""
    var key = repo.lower()
    for ref l in c.libs:
        if l.repo.lower() == key:
            return l.repo
        for ref a in l.aliases:
            if a.lower() == key:
                return l.repo
    return String()


def _section(c: Cache, repo: String, text: String) raises -> String:
    """`repo`'s section as the weekly run would write it now."""
    for ref l in c.libs:
        if l.repo == repo:
            return spotlight_markdown(l, now() * 1_000_000, clean_text(text))
    return String()


def _head(title: String, e: Editor) -> String:
    return String(
        EDITOR_CSS,
        "<div class=ed><p class=note>Editor: ", html_escape(e.name),
        " · <a href='/editor/weekly'>Issue</a> · <a href='/editor/spotlights'>Spotlight queue</a> · <a href='/editor/blogs'>Blogs</a> · ",
        "<form method=post action='/editor/logout' style='display:inline'>",
        "<button type=submit>Log out</button></form></p>",
        "<h1>", html_escape(title), "</h1>",
    )


def _no_store(var resp: Response) raises -> Response:
    resp.headers.set("Cache-Control", NO_STORE)
    resp.headers.set("X-Robots-Tag", "noindex")
    return resp^


def _see(location: String) raises -> Response:
    var r = redirect(location, 303)
    return _no_store(r^)


def _msg(text: String) -> String:
    return String("<p class=msg role=status>", html_escape(text), "</p>")


def login_page(goto: String, error: String = "") raises -> Response:
    var body = String(
        EDITOR_CSS, "<div class=ed><h1>Editor login</h1>",
        "<p class=note>With your morca login (the one for orca.mojourney.dev).</p>",
        _msg(error) if error else String(),
        "<form method=post action='/editor/login'>",
        "<input type=hidden name=next value='", html_escape(goto), "'>",
        "<div class=row><label>Name <input name=name autocomplete=username required></label></div>",
        "<div class=row><label>Password <input name=password type=password autocomplete=current-password required></label></div>",
        "<div class=row><button type=submit>Log in</button></div></form></div>",
    )
    var resp = _page("Editor login", body^, "")
    if error:
        resp.status = 401
        resp.reason = "Unauthorized"
    return _no_store(resp^)


def library_options(c: Cache, past: List[Past]) raises -> String:
    """The `<datalist>` that completes "Add a library": the census's
    libraries in the cache's order (most Mojo first), without those
    already spotlighted or gone from GitHub."""
    var used = Dict[String, Bool]()
    for ref p in past:
        used[p.repo.lower()] = True
    var h = String("<datalist id=libraries>")
    for ref l in c.libs:
        if gone_from_github(l.state) or is_used(l, used):
            continue
        h += String("<option value='", html_escape(l.repo), "'>")
    h += "</datalist>"
    return h^


def queue_page(req: Request, c: Cache, e: Editor) raises -> Response:
    var root = queue_root()
    var queue = load_all(root)
    var past = past_spotlights()
    var first = String()
    for ref q in queue:
        if q.priority > 0 and words(q.text) > 0 and not used_week(past, q.repo):
            first = q.repo.copy()
            break
    var h = _head("Spotlight queue", e)
    if req.query_param("saved") == "1":
        h += _msg("Priorities saved.")
    if first:
        h += String(
            "<p>The next weekly run takes <a href='/editor/spotlight/", html_escape(first), "'>",
            html_escape(first), "</a>: the highest priority not yet spotlighted.</p>",
        )
    else:
        h += "<p>Nothing queued is left, so the next weekly run picks the most active library itself.</p>"
    h += (
        "<p class=note>Higher priority goes first; equal ones, the one saved first. Priority 0 parks an"
        " entry: kept, never taken. A library is spotlighted once.</p>"
    )
    h += "<form method=post action='/editor/spotlights'><table><tr><th>Priority</th><th>Library</th><th>Words</th><th>Saved</th><th>Status</th><th></th></tr>"
    for ref q in queue:
        var w = used_week(past, q.repo)
        var status = String("Spotlighted in ", w) if w else (
            String("Parked") if q.priority <= 0 else String("Queued")
        )
        h += String(
            "<tr><td><input type=number name='p:", html_escape(q.repo), "' value='", q.priority,
            "' step=1></td><td><a href='/editor/spotlight/", html_escape(q.repo), "'>", html_escape(q.repo),
            "</a></td><td>", words(q.text), "</td><td>", html_escape(q.saved_by), ", ", _day(q.saved_at),
            "</td><td>", status, "</td><td><a href='/editor/spotlight/", html_escape(q.repo),
            "' aria-label='Edit ", html_escape(q.repo), "'>Edit</a></td></tr>",
        )
    if len(queue) == 0:
        h += "<tr><td colspan=6 class=note>The queue is empty.</td></tr>"
    h += "</table>"
    if len(queue) > 0:
        h += "<div class=row><button type=submit>Save priorities</button></div>"
    h += "</form>"
    h += (
        "<h2>Add a library</h2><form method=get action='/editor/spotlight'><div class=row>"
        "<input name=repo list=libraries size=40 autocomplete=off aria-label='Library' placeholder='owner/name' required"
        " pattern='[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+'>"
        "<button type=submit>Open</button></div></form>"
    )
    h += library_options(c, past)
    h += (
        "<p class=note>Or use the Spotlight link on a library's page.</p>"
    )
    h += "<h2>Past spotlights</h2><table><tr><th>Week</th><th>Library</th><th>From</th></tr>"
    for ref p in past:
        h += String(
            "<tr><td><a href='/weekly/", html_escape(p.week), "'>", html_escape(p.week), "</a></td><td>",
            "<a href='/editor/spotlight/", html_escape(p.repo), "'>", html_escape(p.repo), "</a></td><td>",
            html_escape(p.source), "</td></tr>",
        )
    if len(past) == 0:
        h += "<tr><td colspan=3 class=note>None yet.</td></tr>"
    h += "</table></div>"
    return _no_store(_page("Spotlight queue", h^, "weekly"))


def edit_page(req: Request, c: Cache, e: Editor, jobs: Int) raises -> Response:
    var asked = String(req.param("owner"), "/", req.param("name"))
    var repo = _library(c, asked)
    if not repo:
        var body = String(
            _head("Spotlight", e), _msg(String(asked, " isn't a library in the census.")), "</div>"
        )
        var resp = _page("Spotlight", body^, "weekly")
        resp.status = 404
        resp.reason = "Not Found"
        return _no_store(resp^)
    if repo != asked:
        return _see(String("/editor/spotlight/", repo))
    ref dj = Pointer[DraftJobs, MutUnsafeUntrackedOrigin](unsafe_from_address=jobs)[]
    var root = queue_root()
    var queued = load(root, repo)
    var past = past_spotlights()
    var week = used_week(past, repo)
    var job = dj.state(repo)
    var text = String()
    var priority = 1
    var notes = String()
    if req.query_param("saved") == "1":
        notes += _msg("Saved to the queue.")
    if queued:
        text = queued.value().text.copy()
        priority = queued.value().priority
        notes += String(
            "<p>Queued with priority ", priority, ", saved by ", html_escape(queued.value().saved_by), ", ",
            _day(queued.value().saved_at), ".</p>",
        )
    elif week:
        for ref p in past:
            if p.week == week:
                text = section_text(p.markdown)
    if week:
        notes += String(
            "<p>Spotlighted in <a href='/weekly/", week, "'>", week,
            "</a>: the weekly run won't take it again.</p>",
        )
    var refresh = False
    match job:
        case .none():
            if not queued and not week and not text:
                notes += "<p>Not queued. Draft a text with the model, or write one, and save it.</p>"
        case .pending():
            notes += _msg("Drafting with GLM 5.3; this page reloads until the draft is ready (about a minute).")
            refresh = True
        case .ready(draft):
            if req.query_param("draft") == "1" or not text:
                text = draft.copy()
                notes += _msg("The draft is below, not saved yet: edit it and save.")
            else:
                notes += String(
                    "<p class=note>A draft is ready: <a href='/editor/spotlight/", repo,
                    "?draft=1'>put it in the editor</a> (replaces the text below until you save).</p>",
                )
        case .failed(error):
            notes += _msg(String("The draft failed: ", error))
    var h = _head(String("Spotlight: ", repo), e)
    h += notes
    h += String(
        "<p><a href='/repos/", repo, "'>The library's page</a> · <a href='https://github.com/", repo,
        "' rel=noopener>GitHub</a></p>",
        "<form method=post action='/editor/spotlight/", repo, "'>",
        "<textarea name=text aria-label='Spotlight text'>", html_escape(text), "</textarea>",
        "<p class=note>", words(text), " words; two short paragraphs, 80 to 150 words. A blank line",
        " separates paragraphs. The line under them (links, stars, forks, age, license) is added for you.</p>",
        "<div class=row><label>Priority <input type=number name=priority step=1 value='", priority,
        "'></label>",
        "<button type=submit name=action value=save>Save to the queue</button>",
        "<button type=submit name=action value=draft>Draft with GLM 5.3</button>",
    )
    if queued:
        h += "<button type=submit name=action value=remove>Remove from the queue</button>"
    h += "</div></form>"
    if text:
        h += String(
            "<h2>Preview</h2><div class=preview>",
            markdown_html(_section(c, repo, text)), "</div>",
        )
    h += "</div>"
    var resp = _page(String("Spotlight: ", repo), h^, "weekly")
    if refresh:
        resp.headers.set("Refresh", "5")
    return _no_store(resp^)


# ── blogs ────────────────────────────────────────────────────────────────────


def recent_posts(limit: Int = RECENT_POSTS) raises -> List[Post]:
    """The newest posts of `digest.blog_posts` (by date published, else
    first seen), at most `limit`."""
    var out = List[Post]()
    var t = try_load("digest", "blog_posts")
    if not t or not t.value().metadata.has_current_snapshot:
        return out^
    for b in t.value().scan().to_batches():
        for ref p in post_rows(b):
            out.append(p.copy())
    for i in range(1, len(out)):
        var j = i
        while j > 0 and _when(out[j - 1]) < _when(out[j]):
            out.swap_elements(j - 1, j)
            j -= 1
    if len(out) > limit:
        out.resize(limit, Post("", "", "", "", 0, "", 0, False))
    return out^


def _when(p: Post) -> Int64:
    return p.published if p.published != 0 else p.first_seen


def last_checks() raises -> Dict[String, FeedCheck]:
    """Each feed's row of `digest.blog_feeds`, by URL."""
    var out = Dict[String, FeedCheck]()
    var t = try_load("digest", "blog_feeds")
    if not t or not t.value().metadata.has_current_snapshot:
        return out^
    for b in t.value().scan().to_batches():
        for ref k in feed_checks(b):
            out[k.feed.url] = k.copy()
    return out^


def _button(action: String, url: String, label: String, field: String = "url") -> String:
    return String(
        "<form method=post action='/editor/blogs' style='display:inline'>",
        "<input type=hidden name=action value='", action, "'>",
        "<input type=hidden name=", field, " value='", html_escape(url), "'>",
        "<button type=submit>", label, "</button></form>",
    )


def _date(micros: Int64) -> String:
    if micros == 0:
        return String("–")
    return String(micros_to_iso(micros)[byte=0:10])


def blogs_page(req: Request, e: Editor) raises -> Response:
    var root = queue_root()
    var feeds = load_feeds(root)
    var hidden = load_hidden(root)
    var checks = last_checks()
    var h = _head("Blogs", e)
    var said = req.query_param("msg")
    match said:
        case "added":
            h += _msg("Feed added. Its posts appear after blog_feeds' next run (daily at 04:00 Pacific).")
        case "bad":
            h += _msg("That isn't an http(s) feed URL, or the name is missing.")
        case "dup":
            h += _msg("That feed is already in the list.")
        case "saved":
            h += _msg("Saved.")
        case _:
            pass
    h += (
        "<p class=note>The feeds blog_feeds reads every morning for the issue's Blogs section, which lists"
        " the posts published in the week (Monday to Sunday UTC). A paused feed isn't read; its posts are"
        " kept. A removed feed's posts leave the issue.</p>"
    )
    h += "<h2>Feeds</h2><table><tr><th>Blog</th><th>Feed</th><th>State</th><th>Last read</th><th></th></tr>"
    for ref f in feeds:
        var last = String("Not read yet")
        if f.url in checks:
            ref k = checks[f.url]
            last = String(_day(k.checked_at // 1_000_000), ": ", html_escape(k.status))
            if k.status == "ok":
                last += String(", ", k.items, " items, ", k.new_posts, " new")
            elif k.error:
                last += String(" (", html_escape(k.error), ")")
        var name = html_escape(f.name)
        if f.site:
            name = String("<a href='", html_escape(f.site), "' rel=noopener>", name, "</a>")
        h += String(
            "<tr><td>", name, "</td><td><a href='", html_escape(f.url), "' rel=noopener>",
            html_escape(f.url), "</a></td><td>", "Active" if f.active else "Paused", "</td><td>", last,
            "</td><td>",
            _button("pause", f.url, "Pause") if f.active else _button("resume", f.url, "Resume"),
            " ", _button("remove", f.url, "Remove"), "</td></tr>",
        )
    if len(feeds) == 0:
        h += "<tr><td colspan=5 class=note>No feeds: the issue has no Blogs section.</td></tr>"
    h += "</table>"
    h += (
        "<h2>Add a feed</h2><form method=post action='/editor/blogs'>"
        "<input type=hidden name=action value=add><div class=row>"
        "<label>Feed URL <input name=url type=url size=40 required placeholder='https://example.com/rss.xml'></label>"
        "<label>Name <input name=name size=16 required placeholder='Modular'></label>"
        "<label>Site <input name=site type=url size=30 placeholder='https://example.com/blog'></label>"
        "<button type=submit>Add</button></div>"
        "<p class=note>RSS 2.0 or Atom. Titles that start with the name and a colon (<q>Modular: </q>) lose it.</p></form>"
    )
    var posts = recent_posts()
    h += String(
        "<h2>Recent posts</h2><p class=note>The newest ", RECENT_POSTS,
        ". A hidden post is left out of the issue, from the next one assembled.</p>",
        "<table><tr><th>Published</th><th>Blog</th><th>Title</th><th>In the issue</th><th></th></tr>",
    )
    for ref p in posts:
        var hid = p.link in hidden
        h += String(
            "<tr><td>", _date(p.published), "</td><td>", html_escape(p.blog), "</td><td><a href='",
            html_escape(p.link), "' rel=noopener>", html_escape(one_line(p.title)), "</a></td><td>",
            "Hidden" if hid else "Shown", "</td><td>",
            _button("unhide", p.link, "Unhide", "link") if hid else _button("hide", p.link, "Hide", "link"),
            "</td></tr>",
        )
    if len(posts) == 0:
        h += "<tr><td colspan=5 class=note>None yet: blog_feeds hasn't stored any.</td></tr>"
    h += "</table></div>"
    return _no_store(_page("Blogs", h^, "weekly"))


def blogs_post(req: Request, e: Editor) raises -> Response:
    """Applies one of the page's forms and goes back to it."""
    var root = queue_root()
    var f = form(req)
    var action = f.get("action", String())
    if action == "hide" or action == "unhide":
        var link = String(f.get("link", String()).strip())
        if not web_link(link):
            return _see("/editor/blogs?msg=bad")
        var hidden = load_hidden(root)
        if action == "hide":
            hidden[link] = True
        elif link in hidden:
            _ = hidden.pop(link)
        save_hidden(root, hidden)
        return _see("/editor/blogs?msg=saved")
    var url = String(f.get("url", String()).strip())
    if not web_link(url):
        return _see("/editor/blogs?msg=bad")
    var feeds = load_feeds(root)
    var at = -1
    for k in range(len(feeds)):
        if feeds[k].url == url:
            at = k
    if action == "add":
        var name = one_line(f.get("name", String()))
        var site = String(f.get("site", String()).strip())
        if not name or name.byte_length() > 80 or (site and not web_link(site)):
            return _see("/editor/blogs?msg=bad")
        if at >= 0:
            return _see("/editor/blogs?msg=dup")
        feeds.append(Feed(url, name, site, True, now(), e.name))
        save_feeds(root, feeds)
        return _see("/editor/blogs?msg=added")
    if at < 0:
        return _see("/editor/blogs")
    match action:
        case "pause" | "resume":
            feeds[at].active = action == "resume"
        case "remove":
            _ = feeds.pop(at)
        case _:
            return _see("/editor/blogs")
    save_feeds(root, feeds)
    return _see("/editor/blogs?msg=saved")


# ── the issue's text ─────────────────────────────────────────────────────────


def week_to_edit(c: Cache, at: Int64) raises -> Week:
    """The week an editor works on at `at`: last week until its issue is
    out, then the week under way."""
    var this = week_at(at)
    var last = this.prev()
    var name = String(last)
    for ref w in c.weekly:
        if w.week == name:
            return this^
    return last^


def kit_state(week: String) raises -> String:
    """How the week's draft in Kit stands (`digest.broadcasts`,
    `digest.kit_updates`), as a sentence; "" for a week without one."""
    var at = Int64(-1)
    var how = String()
    for name in ["broadcasts", "kit_updates"]:
        var t = try_load("digest", name)
        if not t or not t.value().metadata.has_current_snapshot:
            continue
        for b in t.value().scan().select(["week", "created_at", "how"]).to_batches():
            var iw = col(b, "week")
            var iat = col(b, "created_at")
            var ihow = col(b, "how")
            for r in range(b.num_rows):
                if str_at(b.column(iw), r) == week and i64_at(b.column(iat), r) > at:
                    at = i64_at(b.column(iat), r)
                    how = str_at(b.column(ihow), r)
    if not how:
        return String()
    var day = _day(at // 1_000_000)
    if how == "kept: edited in Kit":
        return String("Kit's draft was left as it is (", day, "): it was edited in Kit, so change it there.")
    if how == "kept: scheduled or sent":
        return String("Kit's broadcast was left as it is (", day, "): it is scheduled, published or sent.")
    if how == "kept: not in Kit":
        return String("Kit no longer has the week's draft (", day, ").")
    return String("Kit's draft ", "was updated" if how == "updated" else "was made", " ", day, ".")


def issue_page(req: Request, c: Cache, e: Editor, notice: String = "") raises -> Response:
    """The editor's text of a week's issue, with its placeholders; `notice`
    is shown on top."""
    var name = String(req.param("week"))
    if not valid_week(name):
        return _see("/editor/weekly")
    var week = Week.parse(name)
    var start = week_start(week)
    var saved = load_text(queue_root(), name)
    var body = saved.value().text.copy() if saved else default_text()
    var out = False
    for ref w in c.weekly:
        if w.week == name:
            out = True
    var made = read_sections(name)
    var again = Bool(made) and made.value().source == ISSUE
    out = out or again
    var h = _head(String("Issue: ", week_words(start)), e)
    h += String(
        "<p><a href='/editor/weekly/", String(week.prev()), "'>&larr; ", String(week.prev()), "</a> · ", name,
        " · <a href='/editor/weekly/", String(week.next()), "'>", String(week.next()), " &rarr;</a></p>",
    )
    match req.query_param("msg"):
        case "saved":
            h += _msg("Saved.")
        case "reset":
            h += _msg("Back to the usual sections.")
        case "mine":
            h += _msg("The section is now part of your text: edit it as you like. No run changes it any more.")
        case "queued":
            h += _msg(
                "Publishing again. The site follows within about half an hour, and Kit's draft in a minute or"
                " two if it wasn't edited there; this page then says how it went."
            )
        case _:
            pass
    if notice:
        h += _msg(notice)
    if again:
        h += _msg(String(
            name, " is published. Save keeps your changes here; Publish again puts them on the site and in",
            " Kit's draft, with the sections as they were published.",
        ))
        var kit = kit_state(name)
        if kit:
            h += String("<p>", html_escape(kit), "</p>")
    elif out:
        h += _msg(String(
            name, " is published. What you save here is used only if weekly_digest runs that week again,",
            " and Kit's draft stays as it is.",
        ))
    if saved:
        h += String(
            "<p>Saved by ", html_escape(saved.value().saved_by), ", ", _day(saved.value().saved_at), ".</p>"
        )
    elif not out:
        h += "<p>Nothing written yet: without a text the issue has these sections in this order.</p>"
    for p in problems(body):
        h += _msg(p)
    h += String(
        "<form id=issue method=post action='/editor/weekly/", name, "'>",
        "<textarea class=issue name=text aria-label='Issue text'>", html_escape(body), "</textarea>",
        "<p class=note>Write around the placeholders. The run on the Monday after the week, at 04:30 Pacific,",
        " puts each section where its placeholder is, publishes the issue and makes Kit's draft from it; your",
        " own words stay as they are. Move a placeholder to move its section, or delete it to leave the",
        " section out. Markdown: ## headings, - bullets, [text](https://…) links, **bold**, *italics*, `code`.",
        " The first paragraph is the issue's summary on the site and in the email's preview.</p>",
        "<div class=row><button type=submit name=action value=save>Save</button>",
    )
    if again:
        h += "<button type=submit name=action value=publish>Save and publish again</button>"
    if saved:
        h += "<button type=submit name=action value=reset>Discard and start over</button>"
    h += "</div></form><h2>Placeholders</h2><table><tr><th>Line</th><th>What the run puts there</th><th></th></tr>"
    var without = Dict[String, Bool]()
    for p in left_out(body):
        without[p] = True
    var there = Dict[String, Bool]()
    for l in body.split("\n"):
        there[placeholder_of(String(l))] = True
    var shown = Dict[String, String]()
    for p in placeholders():
        var state = String()
        var stand_in = String("*[ ", p[1], " ]*")
        if made and p[0] in made.value().by_name:
            stand_in = made.value().by_name[p[0]]
            if not stand_in.strip():
                state = "Nothing so far"
                stand_in = String("*[ ", p[1], ": nothing so far ]*")
            elif p[0] in there:
                # In the form, so what is typed and not saved yet goes along.
                state = String(
                    "<button type=submit form=issue name=mine value=", p[0], ">Make it mine</button>"
                )
        if p[0] in without:
            state = "Left out"
        h += String(
            "<tr><td><code>{{", p[0], "}}</code></td><td>", html_escape(p[1]), "</td><td>", state, "</td></tr>",
        )
        shown[p[0]] = stand_in
    h += "</table><p class=note>Make it mine saves your text with the section in place of its line, for you to edit.</p>"
    h += "<h2>Preview</h2>"
    if again:
        h += String("<p class=note>With the sections as published, ", _day(made.value().at // 1_000_000), ".</p>")
    elif made:
        h += String(
            "<p class=note>With the week's sections as of ", _day(made.value().at // 1_000_000),
            ". They are made again every night, and once more for the issue on Monday.</p>",
        )
    h += String("<div class=preview>", markdown_html(fill(body, shown)), "</div></div>")
    return _no_store(_page(String("Issue ", name), h^, "weekly"))


def _publish(week: String, e: Editor) raises -> String:
    """Starts weekly_publish for `week` as the editor; returns why not, ""
    when it is queued."""
    var r = morca_ui(
        "POST", "/pipelines/weekly_publish/runs", String('{"partitions":', json_quote(week), "}"), e.token
    )
    if r.status == 200:
        return ""
    var b = r.body.as_bytes()
    var why = text(b, field(b, Range(0, len(b)), "error"))
    return why if why else String("the morca UI answered HTTP ", r.status)


def issue_save(req: Request, c: Cache, e: Editor) raises -> Response:
    """Saves a week's text, with a section taken into it or published again
    if asked, or goes back to the usual sections."""
    var name = String(req.param("week"))
    if not valid_week(name):
        return _see("/editor/weekly")
    var f = form(req)
    var root = queue_root()
    if f.get("action", String()) == "reset":
        remove_text(root, name)
        return _see(String("/editor/weekly/", name, "?msg=reset"))
    var body = String(f.get("text", String()).replace("\r\n", "\n").strip())
    if not body:
        return _see(String("/editor/weekly/", name))
    var msg = "saved"
    var mine = f.get("mine", String())
    if mine:
        var made = read_sections(name)
        if made and mine in made.value().by_name:
            var own = make_mine(body, mine, made.value().by_name[mine])
            if own.strip() != body:
                body = String(own.strip())
                msg = "mine"
    save_text(root, IssueText(name, String(body, "\n"), now(), e.name))
    if f.get("action", String()) == "publish":
        var why = _publish(name, e)
        if why:
            return issue_page(req, c, e, String("Saved, but not published again: ", why, "."))
        msg = "queued"
    return _see(String("/editor/weekly/", name, "?msg=", msg))


# ── drafting off the server thread ───────────────────────────────────────────


union DraftState(Copyable):
    """Where a library's spotlight draft is."""

    case none()
    """Not asked for."""
    case pending()
    """Asked for, or being written."""
    case ready(String)
    """The draft's text."""
    case failed(String)
    """Why there is no draft."""


struct DraftJobs(Movable):
    """The drafts asked for and their results, shared by the request
    handlers and `draft_worker` under a mutex."""

    var _lock: Mutex
    var pending: List[String]
    var busy: String
    var done: Dict[String, DraftState]
    var cache: Int
    """The address of the `Swap[Cache]`, for the libraries."""

    def __init__(out self, cache: Int) raises:
        self._lock = Mutex()
        self.pending = List[String]()
        self.busy = String()
        self.done = Dict[String, DraftState]()
        self.cache = cache

    def ask(mut self, repo: String):
        self._lock.lock()
        if repo != self.busy and repo not in self.pending:
            self.pending.append(repo)
            if repo in self.done:
                try:
                    _ = self.done.pop(repo)
                except:
                    pass
        self._lock.unlock()

    def take(mut self) -> String:
        self._lock.lock()
        var r = String()
        if len(self.pending) > 0:
            r = self.pending.pop(0)
            self.busy = r.copy()
        self._lock.unlock()
        return r^

    def finish(mut self, repo: String, var got: DraftState):
        self._lock.lock()
        self.done[repo] = got^
        self.busy = String()
        self._lock.unlock()

    def forget(mut self, repo: String):
        self._lock.lock()
        if repo in self.done:
            try:
                _ = self.done.pop(repo)
            except:
                pass
        self._lock.unlock()

    def state(mut self, repo: String) -> DraftState:
        self._lock.lock()
        var out: DraftState = .none()
        if repo == self.busy or repo in self.pending:
            out = .pending()
        elif repo in self.done:
            try:
                out = self.done[repo].copy()
            except:
                pass
        self._lock.unlock()
        return out^


def draft_one(c: Cache, repo: String) raises -> DraftState:
    """A draft of `repo`'s spotlight from its last seven days, as the
    weekly run writes one."""
    var start = now() - 7 * 86400
    var d = WeekData(c.libs.copy(), start)
    var cand = d.candidate(repo)
    if not cand:
        return .failed(String(repo, " isn't a library in the census"))
    var got = write_spotlight(material(cand.value(), readme(repo)))
    if got.text:
        return .ready(got.text.copy())
    return .failed(got.error.copy())


def draft_worker(arg: OpaquePtr) -> OpaquePtr:
    """The thread that writes the drafts `DraftJobs` is asked for, one at
    a time; `arg` is the `DraftJobs`'s address."""
    ref dj = Pointer[DraftJobs, MutUnsafeUntrackedOrigin](unsafe_from_address=Int(arg))[]
    ref sw = Pointer[Swap[Cache], MutUnsafeUntrackedOrigin](unsafe_from_address=dj.cache)[]
    while True:
        var repo = dj.take()
        if not repo:
            sleep(2.0)
            continue
        var got: DraftState
        try:
            var held = sw.get()
            got = draft_one(held[], repo)
        except e:
            got = .failed(String(e))
        if case .failed(error) = got:
            print("console: spotlight draft of", repo, ": failed", error)
        else:
            print("console: spotlight draft of", repo, ": ready")
        dj.finish(repo, got^)
    return OpaquePtr(unsafe_from_address=0)


# ── the routes ───────────────────────────────────────────────────────────────


@fieldwise_init
struct EditorSite(Copyable, Handler):
    """One of the /editor routes."""

    var cache: Int
    """The address of the `Swap[Cache]`."""
    var jobs: Int
    """The address of the `DraftJobs`."""
    var kind: EditorRoute

    def serve(self, req: Request) raises -> Response:
        try:
            return self._serve(req)
        except err:
            print("console: editor:", err)
            var body = String(EDITOR_CSS, "<div class=ed><h1>Editor</h1>", _msg(String("Something failed: ", err)), "</div>")
            var resp = _page("Editor", body^, "")
            resp.status = 500
            resp.reason = "Internal Server Error"
            return _no_store(resp^)

    def _serve(self, req: Request) raises -> Response:
        if self.kind == .login_form:
            return login_page(safe_next(req.query_param("next")))
        if req.method == "POST" and not same_origin(req):
            var r = Response(status=403, reason="Forbidden", body=List[UInt8]("a form of another site".as_bytes()))
            return _no_store(r^)
        if self.kind == .login:
            return self._login(req)
        if self.kind == .logout:
            return self._logout(req)
        var ed = editor_of(req)
        if not ed:
            if req.method == "POST":
                return _see("/editor/login")
            var path = req.url
            var q = path.find("?").or_else(-1)
            if q >= 0:
                var bare = String(path[byte=:q])
                path = bare^
            return _see(String("/editor/login?next=", path))
        ref e = ed.value()
        ref sw = Pointer[Swap[Cache], MutUnsafeUntrackedOrigin](unsafe_from_address=self.cache)[]
        var held = sw.get()
        ref c = held[]
        if not c.ready:
            var cold = Response(status=503, reason="Service Unavailable", body=List[UInt8]())
            cold.headers.set("Retry-After", "5")
            cold.headers.set("Refresh", "5")
            return _no_store(cold^)
        match self.kind:
            case .queue:
                return queue_page(req, c, e)
            case .queue_post:
                return self._priorities(req, e)
            case .add:
                var repo = String(url_decode(req.query_param("repo")).strip())
                if not valid_repo(repo):
                    return _see("/editor/spotlights")
                return _see(String("/editor/spotlight/", repo))
            case .edit:
                return edit_page(req, c, e, self.jobs)
            case .edit_post:
                return self._edit(req, c, e)
            case .blogs:
                return blogs_page(req, e)
            case .blogs_post:
                return blogs_post(req, e)
            case .issue:
                return _see(String("/editor/weekly/", String(week_to_edit(c, now()))))
            case .issue_edit:
                return issue_page(req, c, e)
            case .issue_post:
                return issue_save(req, c, e)
            case .login_form | .login | .logout:
                raise Error("editor: a login route reached the signed-in routes")

    def _login(self, req: Request) raises -> Response:
        var f = form(req)
        var goto = safe_next(f.get("next", String()))
        var name = String(f.get("name", String()).strip())
        var password = f.get("password", String())
        if not name or not password:
            return login_page(goto, "Give a name and a password.")
        var r = morca_ui(
            "POST", "/api/login",
            String(
                '{"name":', json_quote(name), ',"password":', json_quote(password),
                ',"label":"census console editor","days":', DAYS, "}",
            ),
        )
        var b = r.body.as_bytes()
        var all = Range(0, len(b))
        if r.status != 200:
            var why = text(b, field(b, all, "error"))
            return login_page(goto, why if why else String("The morca UI answered HTTP ", r.status, "."))
        var token = text(b, field(b, all, "token"))
        var user = text(b, field(b, all, "user"))
        if not token:
            return login_page(goto, "The morca UI gave no token.")
        var resp = redirect(goto, 303)
        var ck = _cookies(req, String(user if user else name, ":", token), DAYS * 86400)
        resp.headers.append("Set-Cookie", ck[0])
        resp.headers.append("Set-Cookie", ck[1])
        return _no_store(resp^)

    def _logout(self, req: Request) raises -> Response:
        var e = _split(cookie(req, COOKIE))
        if e.token:
            try:
                _ = morca_ui("POST", "/api/logout", token=e.token)
            except err:
                print("console: editor logout:", err)
        var resp = redirect("/weekly", 303)
        var ck = _cookies(req, String(), 0)
        resp.headers.append("Set-Cookie", ck[0])
        resp.headers.append("Set-Cookie", ck[1])
        return _no_store(resp^)

    def _priorities(self, req: Request, e: Editor) raises -> Response:
        var root = queue_root()
        var f = form(req)
        for q in load_all(root):
            var key = String("p:", q.repo)
            if key not in f:
                continue
            var p: Int
            try:
                p = Int(String(f[key].strip()))
            except:
                continue
            if p == q.priority:
                continue
            save(root, Queued(q.repo, q.text, p, now(), e.name))
        return _see("/editor/spotlights?saved=1")

    def _edit(self, req: Request, c: Cache, e: Editor) raises -> Response:
        var asked = String(req.param("owner"), "/", req.param("name"))
        var repo = _library(c, asked)
        if not repo:
            return _see(String("/editor/spotlight/", asked))
        ref dj = Pointer[DraftJobs, MutUnsafeUntrackedOrigin](unsafe_from_address=self.jobs)[]
        var f = form(req)
        var action = f.get("action", String())
        var root = queue_root()
        if action == "draft":
            dj.ask(repo)
            return _see(String("/editor/spotlight/", repo))
        if action == "remove":
            remove(root, repo)
            return _see("/editor/spotlights")
        var t = clean_text(f.get("text", String()))
        if words(t) == 0:
            return _see(String("/editor/spotlight/", repo))
        var p = 1
        try:
            p = Int(String(f.get("priority", String("1")).strip()))
        except:
            pass
        save(root, Queued(repo, t, p, now(), e.name))
        dj.forget(repo)
        return _see(String("/editor/spotlight/", repo, "?saved=1"))
