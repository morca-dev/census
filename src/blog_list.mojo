"""The editor's choices for the issue's Blogs section: which feeds to
follow (`feeds.json`) and which posts to leave out (`hidden.json`), edited
in the console at /editor/blogs.

Two JSON files under `<root>/blogs/`, the root the spotlight queue uses
(`spotlight_queue.queue_root`: `s3://bucket/editor` beside
`s3://bucket/warehouse`). As with the queue, the console is the only
writer and the pipelines only read, so the console commits to no table:
blog_feeds copies the list into `digest.blog_feeds` and the hidden flags
into `digest.blog_posts` on each run, and weekly_digest reads the hidden
list itself when it assembles an issue, so a post hidden on Sunday night
is left out on Monday.

Until the editor first changes the list, `feeds.json` doesn't exist and
the list is `SEEDS`: Modular's blog and morca's.
"""

from std.os.path import exists

from objectstore.fileio import FileIOResolver

from blogs import Feed, web_link
from command import make_dirs
from jscan import Range, each, field, raw, text
from lake import json_quote


comptime SEEDED_AT = Int64(1_797_811_200)
"""2026-12-21 00:00 UTC, when the seeds were added."""


def seeds() -> List[Feed]:
    """The list before the editor changes it."""
    return [
        Feed(
            "https://www.modular.com/blog/rss.xml", "Modular", "https://www.modular.com/blog", True,
            SEEDED_AT, "seed",
        ),
        Feed("https://morca.dev/blog/rss.xml", "morca", "https://morca.dev/blog/", True, SEEDED_AT, "seed"),
    ]


def _path(root: String, name: String) -> String:
    return String(root, "/blogs/", name)


def _write(root: String, name: String, data: String) raises:
    var p = _path(root, name)
    if "://" not in p:
        make_dirs(String(p[byte = 0 : p.rfind("/").or_else(0)]))
    FileIOResolver().write(p, data.as_bytes())


def _read(root: String, name: String) raises -> Optional[String]:
    var io = FileIOResolver()
    var p = _path(root, name)
    if "://" not in p and not exists(p):
        return None
    if not io.exists(p):
        return None
    return io.read_text(p)


def encode_feeds(feeds: List[Feed]) -> String:
    var out = String('{"feeds":[')
    for k in range(len(feeds)):
        ref f = feeds[k]
        if k > 0:
            out += ","
        out += String(
            '\n{"url":', json_quote(f.url), ',"name":', json_quote(f.name), ',"site":', json_quote(f.site),
            ',"active":', "true" if f.active else "false", ',"added_at":', f.added_at,
            ',"added_by":', json_quote(f.added_by), "}",
        )
    out += "\n]}\n"
    return out^


def _int(b: Span[UInt8, _], r: Range) -> Int64:
    if not r.found():
        return 0
    try:
        return Int64(Int(raw(b, r)))
    except:
        return 0


def decode_feeds(body: String) raises -> List[Feed]:
    var b = body.as_bytes()
    var all = Range(0, len(b))
    var arr = field(b, all, "feeds")
    if not arr.found():
        raise Error("no feeds in the editor's blog list")
    var out = List[Feed]()
    for r in each(b, arr):
        var url = text(b, field(b, r, "url"))
        if not web_link(url):
            continue
        var active = field(b, r, "active")
        out.append(Feed(
            url, text(b, field(b, r, "name")), text(b, field(b, r, "site")),
            not active.found() or raw(b, active) != "false", _int(b, field(b, r, "added_at")),
            text(b, field(b, r, "added_by")),
        ))
    return out^


def load_feeds(root: String) raises -> List[Feed]:
    """The editor's feeds, in their order; `seeds()` until it saved any."""
    var body = _read(root, "feeds.json")
    if not body:
        return seeds()
    return decode_feeds(body.value())


def save_feeds(root: String, feeds: List[Feed]) raises:
    _write(root, "feeds.json", encode_feeds(feeds))


def encode_hidden(hidden: Dict[String, Bool]) -> String:
    var links = List[String]()
    for e in hidden.items():
        links.append(e.key)
    sort(links)
    var out = String('{"hidden":[')
    for k in range(len(links)):
        if k > 0:
            out += ","
        out += String("\n", json_quote(links[k]))
    out += "\n]}\n"
    return out^


def decode_hidden(body: String) raises -> Dict[String, Bool]:
    var b = body.as_bytes()
    var arr = field(b, Range(0, len(b)), "hidden")
    if not arr.found():
        raise Error("no hidden list in the editor's file")
    var out = Dict[String, Bool]()
    for r in each(b, arr):
        out[text(b, r)] = True
    return out^


def load_hidden(root: String) raises -> Dict[String, Bool]:
    """The links of the posts the editor left out."""
    var body = _read(root, "hidden.json")
    if not body:
        return Dict[String, Bool]()
    return decode_hidden(body.value())


def save_hidden(root: String, hidden: Dict[String, Bool]) raises:
    _write(root, "hidden.json", encode_hidden(hidden))
