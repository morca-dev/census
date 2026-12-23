"""The blogs This Week in Mojo follows: reading their feeds (RSS 2.0 and
Atom, `parse_feed`), their posts as rows of `digest.blog_posts`
(`posts_batch`, `post_rows`) and the issue's Blogs section
(`week_posts`, `blogs_markdown`).

A feed is read with a small scanner over its XML, not a parser: the
elements an item or entry has (`title`, `link`, `guid`, `description`,
`pubDate`; Atom's `title`, `link href`, `id`, `summary` or `content`,
`published` or `updated`), CDATA and the XML and numeric entities. A body
that is neither RSS nor Atom raises, and the step logs it as a broken feed.

Titles lose the blog's own name when they start with it (`Modular: `, on
every post of Modular's feed). A description is HTML in most feeds: its
tags are dropped, it is put on one line and cut at `DESCRIPTION_CHARS`; one
that only repeats the title (Modular's) isn't shown.
"""

from morca.tables import BatchBuilder
from parquet import RecordBatch

from cols import bool_at, col, i64_at, str_at
from jscan import days_from_civil
from lake import add_str_or_null, add_ts_or_null, digest_blog_feeds_schema, digest_blog_posts_schema


comptime DESCRIPTION_CHARS = 220
"""A description's length in the issue, `…` included."""


@fieldwise_init
struct Feed(Copyable, Movable):
    """A blog the editor follows (`blog_list`)."""

    var url: String
    """The feed's URL: its key."""
    var name: String
    """The blog's name, as the issue shows it (`Modular`)."""
    var site: String
    """The blog's own page, or empty."""
    var active: Bool
    """False while paused: not read, its posts kept."""
    var added_at: Int64
    """Seconds since the epoch."""
    var added_by: String


@fieldwise_init
struct Item(Copyable, Movable):
    """One item or entry of a feed, as text."""

    var link: String
    var title: String
    var published: Int64
    """Microseconds since the epoch, 0 when the feed gives none it can read."""
    var description: String


@fieldwise_init
struct Post(Copyable, Movable):
    """A row of `digest.blog_posts`."""

    var link: String
    """The post's URL: one row per link."""
    var feed: String
    """Its feed's URL."""
    var blog: String
    """Its blog's name."""
    var title: String
    var published: Int64
    """Microseconds, 0 when unknown."""
    var description: String
    var first_seen: Int64
    """Microseconds: when a run first stored it."""
    var hidden: Bool
    """Left out of the issue by the editor."""


@fieldwise_init
struct FeedCheck(Copyable, Movable):
    """A row of `digest.blog_feeds`: a feed and what its last read found."""

    var feed: Feed
    var checked_at: Int64
    """Microseconds."""
    var status: String
    """`ok`, `paused` or `failed`."""
    var error: String
    var items: Int
    var new_posts: Int


# ── scanning XML ─────────────────────────────────────────────────────────────


def _at(b: Span[UInt8, _], what: StringSpan, start: Int, end: Int) -> Int:
    """The offset of `what` in `b[start:end]`, or -1."""
    var w = what.as_bytes()
    var m = len(w)
    var i = start
    while i + m <= end:
        if b[i] == w[0]:
            var ok = True
            for k in range(1, m):
                if b[i + k] != w[k]:
                    ok = False
                    break
            if ok:
                return i
        i += 1
    return -1


def _name_ends(c: UInt8) -> Bool:
    return c == UInt8(ord(">")) or c == UInt8(ord(" ")) or c == UInt8(ord("/")) or c == UInt8(ord("\t")) or c == UInt8(ord("\n")) or c == UInt8(ord("\r"))


@fieldwise_init
struct Element(Copyable, ImplicitlyCopyable, Movable):
    """An element's bytes: the open tag `[start, body)`, its content
    `[body, close)`, and `end` after its close tag; `start < 0` when absent."""

    var start: Int
    var body: Int
    var close: Int
    var end: Int

    def found(self) -> Bool:
        return self.start >= 0


def _element(b: Span[UInt8, _], tag: StringSpan, start: Int, end: Int) -> Element:
    """The first `<tag ...>...</tag>` (or `<tag .../>`) in `b[start:end]`,
    by exact name: `<title` isn't `<titles`."""
    var open = String("<", tag)
    var i = start
    while True:
        var s = _at(b, open, i, end)
        if s < 0:
            return Element(-1, -1, -1, -1)
        var after = s + open.byte_length()
        if after >= end or not _name_ends(b[after]):
            i = after
            continue
        var gt = _at(b, ">", after, end)
        if gt < 0:
            return Element(-1, -1, -1, -1)
        if b[gt - 1] == UInt8(ord("/")):
            return Element(s, gt + 1, gt + 1, gt + 1)
        var closing = String("</", tag, ">")
        var c = _at(b, closing, gt + 1, end)
        if c < 0:
            return Element(-1, -1, -1, -1)
        return Element(s, gt + 1, c, c + closing.byte_length())


def _elements(b: Span[UInt8, _], tag: StringSpan, start: Int, end: Int) -> List[Element]:
    var out = List[Element]()
    var i = start
    while True:
        var e = _element(b, tag, i, end)
        if not e.found():
            return out^
        out.append(e)
        i = e.end


def _slice(b: Span[UInt8, _], start: Int, end: Int) -> String:
    return String(StringSpan(unsafe_from_utf8=b[start:end]))


def _attr(b: Span[UInt8, _], e: Element, name: StringSpan) -> String:
    """An attribute of `e`'s open tag, decoded, or empty."""
    var tag = _slice(b, e.start, e.body)
    var tb = tag.as_bytes()
    for q in ['"', "'"]:
        var key = String(" ", name, "=", q)
        var k = _at(tb, key, 0, len(tb))
        if k >= 0:
            var v = k + key.byte_length()
            var c = _at(tb, q, v, len(tb))
            if c > v:
                return decode_entities(_slice(tb, v, c))
    return String()


def _put_utf8(mut out: String, cp: Int):
    if cp <= 0 or cp > 0x10FFFF:
        return
    out += chr(cp)


def decode_entities(s: String) -> String:
    """`s` with XML's five entities and numeric ones (`&#38;`, `&#x26;`)
    replaced, and HTML's `&nbsp;`, `&rsquo;`-style few; others left as
    written."""
    var b = s.as_bytes()
    var n = len(b)
    var amp = _at(b, "&", 0, n)
    if amp < 0:
        return s
    var out = String()
    var plain = 0
    var i = amp
    while i < n:
        if b[i] != UInt8(ord("&")):
            i += 1
            continue
        var semi = _at(b, ";", i + 1, min(n, i + 12))
        if semi < 0:
            i += 1
            continue
        var name = _slice(b, i + 1, semi)
        var rep = String()
        var known = True
        match name:
            case "amp":
                rep = "&"
            case "lt":
                rep = "<"
            case "gt":
                rep = ">"
            case "quot":
                rep = '"'
            case "apos":
                rep = "'"
            case "nbsp":
                rep = " "
            case "rsquo" | "lsquo":
                rep = "’" if name == "rsquo" else "‘"
            case "ldquo":
                rep = "“"
            case "rdquo":
                rep = "”"
            case "hellip":
                rep = "…"
            case "mdash":
                rep = "—"
            case "ndash":
                rep = "–"
            case _ if name.startswith("#"):
                var cp = 0
                var digits = name.as_bytes()
                var hex = len(digits) > 1 and (digits[1] == UInt8(ord("x")) or digits[1] == UInt8(ord("X")))
                var k = 2 if hex else 1
                if k >= len(digits):
                    known = False
                while known and k < len(digits):
                    var c = Int(digits[k])
                    var v = -1
                    if c >= ord("0") and c <= ord("9"):
                        v = c - ord("0")
                    elif hex and c >= ord("a") and c <= ord("f"):
                        v = c - ord("a") + 10
                    elif hex and c >= ord("A") and c <= ord("F"):
                        v = c - ord("A") + 10
                    if v < 0:
                        known = False
                        break
                    cp = cp * (16 if hex else 10) + v
                    if cp > 0x10FFFF:
                        known = False
                    k += 1
                if known:
                    _put_utf8(rep, cp)
            case _:
                known = False
        if not known:
            i += 1
            continue
        out += _slice(b, plain, i)
        out += rep
        i = semi + 1
        plain = i
    out += _slice(b, plain, n)
    return out^


def _text(b: Span[UInt8, _], e: Element) -> String:
    """An element's text: CDATA as it is, the rest with entities decoded."""
    if not e.found():
        return String()
    var out = String()
    var i = e.body
    while i < e.close:
        var c = _at(b, "<![CDATA[", i, e.close)
        if c < 0:
            out += decode_entities(_slice(b, i, e.close))
            break
        out += decode_entities(_slice(b, i, c))
        var stop = _at(b, "]]>", c + 9, e.close)
        if stop < 0:
            out += _slice(b, c + 9, e.close)
            break
        out += _slice(b, c + 9, stop)
        i = stop + 3
    return out^


def one_line(s: String) -> String:
    """`s` with its runs of whitespace as single spaces, trimmed."""
    var out = String()
    var space = False
    for ch in s.codepoint_slices():
        if ch == " " or ch == "\n" or ch == "\r" or ch == "\t" or ch == "\u00a0":
            space = out.byte_length() > 0
            continue
        if space:
            out += " "
            space = False
        out += ch
    return out^


def strip_tags(html: String) -> String:
    """HTML as text: tags dropped (a block's end is a space), entities
    decoded, on one line."""
    var b = html.as_bytes()
    var n = len(b)
    var out = String()
    var plain = 0
    var i = 0
    while i < n:
        if b[i] == UInt8(ord("<")):
            var gt = _at(b, ">", i + 1, n)
            if gt < 0:
                break
            out += _slice(b, plain, i)
            out += " "
            i = gt + 1
            plain = i
            continue
        i += 1
    out += _slice(b, plain, n)
    return one_line(decode_entities(out))


# ── dates ────────────────────────────────────────────────────────────────────


def _num(s: StringSpan) -> Int:
    """`s` as a non-negative integer, or -1."""
    var v = 0
    var b = s.as_bytes()
    if len(b) == 0:
        return -1
    for c in b:
        if c < UInt8(ord("0")) or c > UInt8(ord("9")):
            return -1
        v = v * 10 + Int(c) - ord("0")
    return v


def _month(m: String) -> Int:
    var names: List[String] = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    var l = m.lower()
    for k in range(12):
        if l.startswith(names[k]):
            return k + 1
    return 0


def _hms(t: String) -> Int:
    """`HH:MM[:SS[.fff]]` as seconds, or -1."""
    var parts = t.split(":")
    if len(parts) < 2 or len(parts) > 3:
        return -1
    var h = _num(parts[0])
    var m = _num(parts[1])
    var s = 0
    if len(parts) == 3:
        var sec = String(parts[2])
        var dot = sec.find(".").or_else(-1)
        if dot >= 0:
            var whole = String(sec[byte=:dot])
            sec = whole^
        s = _num(sec)
    if h < 0 or h > 23 or m < 0 or m > 59 or s < 0 or s > 60:
        return -1
    return h * 3600 + m * 60 + s


def _offset(z: String) -> Int:
    """A zone as seconds east of UTC (`GMT`, `Z`, `+0100`, `-05:00`, `EST`),
    or -1 for one it doesn't know (read as UTC by the callers)."""
    var u = z.upper()
    if u == "GMT" or u == "UT" or u == "UTC" or u == "Z" or u == "":
        return 0
    if u == "EST":
        return -5 * 3600
    if u == "EDT":
        return -4 * 3600
    if u == "CST":
        return -6 * 3600
    if u == "CDT":
        return -5 * 3600
    if u == "MST":
        return -7 * 3600
    if u == "MDT":
        return -6 * 3600
    if u == "PST":
        return -8 * 3600
    if u == "PDT":
        return -7 * 3600
    var b = u.as_bytes()
    if len(b) >= 5 and (b[0] == UInt8(ord("+")) or b[0] == UInt8(ord("-"))):
        var digits = String(u[byte=1:]).replace(":", "")
        if digits.byte_length() != 4:
            return -1
        var hh = _num(digits[byte=0:2])
        var mm = _num(digits[byte=2:4])
        if hh < 0 or mm < 0:
            return -1
        var off = hh * 3600 + mm * 60
        return off if b[0] == UInt8(ord("+")) else -off
    return -1


def rfc822_micros(s: String) -> Int64:
    """RSS's `pubDate` (`Fri, 18 Dec 2026 00:00:00 GMT`; the weekday, the
    seconds and the zone may be missing) as microseconds, or 0."""
    var words = List[String]()
    for w in one_line(s).split(" "):
        if w.byte_length() > 0:
            words.append(String(w))
    var k = 0
    if len(words) > 0 and words[0].endswith(","):
        k = 1
    if len(words) - k < 3:
        return 0
    var day = _num(words[k])
    var month = _month(words[k + 1])
    var year = _num(words[k + 2])
    if day < 1 or day > 31 or month == 0 or year < 1970:
        return 0
    if year < 100:
        year += 2000
    var secs = days_from_civil(year, month, day) * 86400
    if len(words) - k >= 4:
        var t = _hms(words[k + 3])
        if t < 0:
            return 0
        secs += t
        if len(words) - k >= 5:
            var off = _offset(words[k + 4])
            if off != -1:
                secs -= off
    return Int64(secs) * 1_000_000


def iso_micros(s: String) -> Int64:
    """Atom's dates (`2026-12-18T10:00:00Z`, with an offset or fractions
    of a second, or the day alone) as microseconds, or 0."""
    var t = String(s.strip())
    if t.byte_length() < 10:
        return 0
    var year = _num(t[byte=0:4])
    var month = _num(t[byte=5:7])
    var day = _num(t[byte=8:10])
    if year < 1970 or month < 1 or month > 12 or day < 1 or day > 31:
        return 0
    var secs = days_from_civil(year, month, day) * 86400
    if t.byte_length() > 10:
        var rest = String(t[byte=11:])
        var b = rest.as_bytes()
        var cut = len(b)
        for k in range(len(b)):
            if b[k] == UInt8(ord("Z")) or b[k] == UInt8(ord("z")) or b[k] == UInt8(ord("+")) or b[k] == UInt8(ord("-")):
                cut = k
                break
        var zone = String(rest[byte=cut:])
        var hms = _hms(String(rest[byte=:cut]))
        if hms < 0:
            return 0
        secs += hms
        var off = _offset(zone)
        if off != -1:
            secs -= off
    return Int64(secs) * 1_000_000


# ── feeds ────────────────────────────────────────────────────────────────────


def _atom_link(b: Span[UInt8, _], entry: Element) -> String:
    """An Atom entry's page: its `link` with `rel="alternate"` or no rel."""
    for e in _elements(b, "link", entry.body, entry.close):
        var rel = _attr(b, e, "rel")
        if rel == "" or rel == "alternate":
            var href = _attr(b, e, "href")
            if href:
                return href
    return String()


def parse_feed(body: String) raises -> List[Item]:
    """The items of an RSS 2.0 feed or the entries of an Atom feed, in the
    feed's order. Raises for a body that is neither."""
    var b = body.as_bytes()
    var n = len(b)
    var out = List[Item]()
    var channel = _element(b, "channel", 0, n)
    if _element(b, "rss", 0, n).found() or channel.found():
        var lo = channel.body if channel.found() else 0
        var hi = channel.close if channel.found() else n
        for it in _elements(b, "item", lo, hi):
            var link = one_line(_text(b, _element(b, "link", it.body, it.close)))
            if not link:
                var guid = _element(b, "guid", it.body, it.close)
                var g = one_line(_text(b, guid))
                if g.startswith("http"):
                    link = g
            var date = _element(b, "pubDate", it.body, it.close)
            if not date.found():
                date = _element(b, "dc:date", it.body, it.close)
            var at = rfc822_micros(_text(b, date))
            if at == 0 and date.found():
                at = iso_micros(_text(b, date))
            out.append(Item(
                link, one_line(_text(b, _element(b, "title", it.body, it.close))), at,
                strip_tags(_text(b, _element(b, "description", it.body, it.close))),
            ))
        return out^
    var feed = _element(b, "feed", 0, n)
    if feed.found():
        for en in _elements(b, "entry", feed.body, feed.close):
            var date = _element(b, "published", en.body, en.close)
            if not date.found():
                date = _element(b, "updated", en.body, en.close)
            var summary = _element(b, "summary", en.body, en.close)
            if not summary.found():
                summary = _element(b, "content", en.body, en.close)
            out.append(Item(
                _atom_link(b, en), one_line(_text(b, _element(b, "title", en.body, en.close))),
                iso_micros(_text(b, date)), strip_tags(_text(b, summary)),
            ))
        return out^
    raise Error("neither an RSS nor an Atom feed")


def strip_blog_name(title: String, name: String) -> String:
    """`title` without a leading `<name>: ` (any case): Modular's feed
    starts every title with `Modular: `."""
    var prefix = String(name, ": ").lower()
    if name and title.lower().startswith(prefix) and title.byte_length() > prefix.byte_length():
        return String(title[byte = prefix.byte_length() :].strip())
    return title


def web_link(url: String) -> Bool:
    """Whether `url` is an http(s) URL without spaces or quotes."""
    if not (url.startswith("https://") or url.startswith("http://")):
        return False
    if url.byte_length() > 2000:
        return False
    for c in url.as_bytes():
        if c <= UInt8(32) or c == UInt8(ord('"')) or c == UInt8(ord("'")) or c == UInt8(ord("<")) or c == UInt8(ord(">")):
            return False
    return True


def feed_posts(feed: Feed, items: List[Item], now_us: Int64) -> List[Post]:
    """A feed's items as posts first seen at `now_us`: titles without the
    blog's name, items without an http(s) link or a title left out, and an
    item listed twice kept once."""
    var out = List[Post]()
    var seen = Dict[String, Bool]()
    for ref it in items:
        if not web_link(it.link) or it.link in seen:
            continue
        var title = strip_blog_name(it.title, feed.name)
        if not title:
            continue
        seen[it.link] = True
        out.append(Post(it.link, feed.url, feed.name, title, it.published, it.description, now_us, False))
    return out^


def merge_posts(
    old: List[Post], fetched: List[Post], feeds: List[Feed], hidden: Dict[String, Bool]
) -> List[Post]:
    """The table's rows after a run: each link once, its first `first_seen`
    kept and the rest as the feed has it now; posts of feeds no longer
    followed dropped; `hidden` as the editor has it."""
    var names = Dict[String, String]()
    for ref f in feeds:
        names[f.url] = f.name
    var at = Dict[String, Int]()
    var out = List[Post]()
    for ref p in old:
        if p.feed not in names or p.link in at:
            continue
        at[p.link] = len(out)
        out.append(p.copy())
    for ref p in fetched:
        if p.feed not in names:
            continue
        if p.link in at:
            ref o = out[at.get(p.link, 0)]
            o.title = p.title.copy()
            o.description = p.description.copy()
            if p.published != 0:
                o.published = p.published
            o.feed = p.feed.copy()
        else:
            at[p.link] = len(out)
            out.append(p.copy())
    for ref p in out:
        p.blog = names.get(p.feed, p.blog)
        p.hidden = p.link in hidden
    return out^


# ── rows ─────────────────────────────────────────────────────────────────────


def posts_batch(posts: List[Post]) raises -> RecordBatch:
    var b = BatchBuilder(digest_blog_posts_schema())
    var c = b.roots.copy()
    for ref p in posts:
        b.add_str(c[0], p.link)
        b.add_str(c[1], p.feed)
        b.add_str(c[2], p.blog)
        b.add_str(c[3], p.title)
        add_ts_or_null(b, c[4], p.published)
        add_str_or_null(b, c[5], p.description)
        b.add_int(c[6], p.first_seen)
        b.add_bool(c[7], p.hidden)
    return b^.build()


def post_rows(batch: RecordBatch) raises -> List[Post]:
    var out = List[Post]()
    var il = col(batch, "link")
    var ifeed = col(batch, "feed")
    var iblog = col(batch, "blog")
    var it = col(batch, "title")
    var ip = col(batch, "published")
    var id = col(batch, "description")
    var ifs = col(batch, "first_seen")
    var ih = col(batch, "hidden")
    for r in range(batch.num_rows):
        out.append(Post(
            str_at(batch.column(il), r), str_at(batch.column(ifeed), r), str_at(batch.column(iblog), r),
            str_at(batch.column(it), r), i64_at(batch.column(ip), r), str_at(batch.column(id), r),
            i64_at(batch.column(ifs), r), bool_at(batch.column(ih), r),
        ))
    return out^


def feeds_batch(checks: List[FeedCheck]) raises -> RecordBatch:
    var b = BatchBuilder(digest_blog_feeds_schema())
    var c = b.roots.copy()
    for ref k in checks:
        b.add_str(c[0], k.feed.url)
        b.add_str(c[1], k.feed.name)
        add_str_or_null(b, c[2], k.feed.site)
        b.add_bool(c[3], k.feed.active)
        b.add_int(c[4], k.feed.added_at * 1_000_000)
        add_str_or_null(b, c[5], k.feed.added_by)
        b.add_int(c[6], k.checked_at)
        b.add_str(c[7], k.status)
        add_str_or_null(b, c[8], k.error)
        b.add_int(c[9], Int64(k.items))
        b.add_int(c[10], Int64(k.new_posts))
    return b^.build()


def feed_checks(batch: RecordBatch) raises -> List[FeedCheck]:
    var out = List[FeedCheck]()
    var iu = col(batch, "url")
    var iname = col(batch, "name")
    var isite = col(batch, "site")
    var iact = col(batch, "active")
    var iadd = col(batch, "added_at")
    var iby = col(batch, "added_by")
    var ichk = col(batch, "checked_at")
    var ist = col(batch, "status")
    var ierr = col(batch, "error")
    var iitems = col(batch, "items")
    var inew = col(batch, "new_posts")
    for r in range(batch.num_rows):
        out.append(FeedCheck(
            Feed(
                str_at(batch.column(iu), r), str_at(batch.column(iname), r), str_at(batch.column(isite), r),
                bool_at(batch.column(iact), r), i64_at(batch.column(iadd), r) // 1_000_000,
                str_at(batch.column(iby), r),
            ),
            i64_at(batch.column(ichk), r), str_at(batch.column(ist), r), str_at(batch.column(ierr), r),
            Int(i64_at(batch.column(iitems), r)), Int(i64_at(batch.column(inew), r)),
        ))
    return out^


# ── the issue's section ──────────────────────────────────────────────────────


def week_posts(posts: List[Post], start: Int64, feeds: List[Feed], hidden: Dict[String, Bool]) -> List[Post]:
    """The posts published in the week whose Monday 00:00 UTC is `start`
    (seconds), as the issue lists them: not hidden (`hidden`, the editor's
    list), of a blog still followed, by blog in the editor's order, then
    oldest first."""
    var lo = start * 1_000_000
    var hi = (start + 7 * 86400) * 1_000_000
    var order = Dict[String, Int]()
    for k in range(len(feeds)):
        order[feeds[k].url] = k
    var out = List[Post]()
    for ref p in posts:
        if p.published < lo or p.published >= hi or p.link in hidden or p.feed not in order:
            continue
        out.append(p.copy())
    for i in range(1, len(out)):
        var j = i
        while j > 0:
            ref a = out[j - 1]
            ref b = out[j]
            var oa = order.get(a.feed, 0)
            var ob = order.get(b.feed, 0)
            if oa < ob or (oa == ob and a.published <= b.published):
                break
            out.swap_elements(j - 1, j)
            j -= 1
    return out^


def _md_text(s: String) -> String:
    """Text for the issue's Markdown: `[`, `]` as parentheses and `` ` ``
    as `'`, so it can't make a link or code."""
    return s.replace("[", "(").replace("]", ")").replace("`", "'")


def _md_url(url: String) -> String:
    """A URL whose `(`, `)` can't end the Markdown link early."""
    return url.replace("(", "%28").replace(")", "%29")


def cut(s: String, limit: Int = DESCRIPTION_CHARS) -> String:
    """`s` cut at a word to at most `limit` bytes, with `…`."""
    if s.byte_length() <= limit:
        return s
    var out = String()
    var last_space = -1
    for ch in s.codepoint_slices():
        if out.byte_length() + ch.byte_length() > limit - 3:
            break
        if ch == " ":
            last_space = out.byte_length()
        out += ch
    if last_space > limit // 2:
        var shorter = String(out[byte=:last_space])
        out = shorter^
    return String(out.rstrip(" ,;:.-–—"), "…")


def _same(a: String, b: String) -> Bool:
    return one_line(a).lower().rstrip(".") == one_line(b).lower().rstrip(".")


def blogs_markdown(posts: List[Post]) -> String:
    """The issue's Blogs section for `week_posts`: a heading per blog, each
    post's title linked, then its description cut short; "" without posts."""
    if len(posts) == 0:
        return String()
    var out = String("## Blogs\n\n")
    var blog = String()
    for ref p in posts:
        if p.blog != blog:
            if blog:
                out += "\n"
            blog = p.blog.copy()
            out += String("### ", _md_text(one_line(blog)), "\n\n")
        var line = String("- [", _md_text(one_line(p.title)), "](", _md_url(p.link), ")")
        var d = one_line(p.description)
        if d and not _same(d, p.title):
            line += String(": ", _md_text(cut(d)))
        out += line + "\n"
    return out^
