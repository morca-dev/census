"""The issue's Blogs section: reading RSS 2.0 and Atom feeds
(`blogs.parse_feed`), titles without the blog's name, posts merged across
runs, the week's posts without the hidden ones (`week_posts`,
`blogs_markdown`), the editor's list (`blog_list`), and the two tables
(`digest.blog_feeds`, `digest.blog_posts`), new and written whole."""

from std.os import getenv
from std.time import perf_counter_ns
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from iceberg.catalog.filesystem import FilesystemCatalog
from iceberg.schema import Schema

from blog_list import decode_feeds, decode_hidden, encode_feeds, encode_hidden, load_feeds, load_hidden, save_feeds, save_hidden, seeds
from blogs import (
    Feed,
    FeedCheck,
    Item,
    Post,
    blogs_markdown,
    cut,
    decode_entities,
    feed_checks,
    feed_posts,
    feeds_batch,
    iso_micros,
    merge_posts,
    parse_feed,
    post_rows,
    posts_batch,
    rfc822_micros,
    strip_blog_name,
    strip_tags,
    week_posts,
)
from issue import issue_markdown, markdown_html
from jscan import micros_to_iso
from lake import DIGEST_BLOG_FEEDS_SCHEMA, DIGEST_BLOG_POSTS_SCHEMA

# Modular's feed as it was on 2026-12-21, cut to three items.
comptime MODULAR_RSS = (
    '<?xml version="1.0" encoding="utf-8"?><rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom"'
    ' xmlns:media="http://search.yahoo.com/mrss/"><channel><title>Modular Blog</title>'
    "<link>https://www.modular.com</link><description>Read the latest news from Modular.</description>"
    "<pubDate>Wed, 09 Dec 2026 23:08:08 GMT</pubDate>"
    '<atom:link href="https://www.modular.com/blog/rss.xml" rel="self" type="application/rss+xml"/>'
    "<item><title>Modular: ai&amp; Signs Letter of Intent to Join Alliance Program</title>"
    "<link>https://www.modular.com/blog/ai-signs-letter-of-intent</link>"
    "<guid>https://www.modular.com/blog/ai-signs-letter-of-intent</guid>"
    "<description>ai&amp; Signs Letter of Intent to Join Alliance Program</description>"
    "<pubDate>Fri, 18 Dec 2026 00:00:00 GMT</pubDate>"
    '<media:thumbnail url="https://cdn.example/a.jpeg"/></item>'
    "<item><title>Modular: MAX 26.8: 20 new models and Mojo 1.3: Sum types</title>"
    "<link>https://www.modular.com/blog/max-26-8</link><guid>https://www.modular.com/blog/max-26-8</guid>"
    "<description>MAX 26.8: 20 new models and Mojo 1.3: Sum types</description>"
    "<pubDate>Thu, 17 Dec 2026 00:00:00 GMT</pubDate></item>"
    "<item><title><![CDATA[Modular: Bringup in <MAX> with plugins]]></title>"
    "<link>https://www.modular.com/blog/plugins</link>"
    "<description>&lt;p&gt;Plugins &amp;amp; more.&lt;/p&gt;</description>"
    "<pubDate>Sun, 06 Dec 2026 00:00:00 GMT</pubDate></item>"
    "</channel></rss>"
)

comptime ATOM = (
    '<?xml version="1.0" encoding="utf-8"?><feed xmlns="http://www.w3.org/2005/Atom">'
    "<title>A blog</title><link href='https://blog.example/'/><updated>2026-12-20T10:00:00Z</updated>"
    "<entry><title type='html'>Strings &amp;amp; bytes</title>"
    "<link rel='replies' href='https://blog.example/a/comments'/>"
    "<link href='https://blog.example/a'/><id>tag:blog.example,2026:a</id>"
    "<published>2026-12-16T23:30:00-02:00</published><updated>2026-12-20T00:00:00Z</updated>"
    "<summary type='html'>&lt;p&gt;How Mojo&amp;#8217;s &lt;code&gt;String&lt;/code&gt; works.&lt;/p&gt;</summary></entry>"
    "<entry><title>Only updated</title><link rel='alternate' href='https://blog.example/b'/>"
    "<updated>2026-12-21T08:00:00.123Z</updated>"
    "<content type='html'><![CDATA[<p>Body <b>here</b></p>]]></content></entry>"
    "</feed>"
)


def _day(iso: String) -> Int64:
    return iso_micros(iso)


def test_rss() raises:
    var items = parse_feed(MODULAR_RSS)
    assert_equal(len(items), 3)
    assert_equal(items[0].title, "Modular: ai& Signs Letter of Intent to Join Alliance Program")
    assert_equal(items[0].link, "https://www.modular.com/blog/ai-signs-letter-of-intent")
    assert_equal(micros_to_iso(items[0].published), "2026-12-18T00:00:00Z")
    assert_equal(items[0].description, "ai& Signs Letter of Intent to Join Alliance Program")
    # CDATA as written; an escaped HTML description as text.
    assert_equal(items[2].title, "Modular: Bringup in <MAX> with plugins")
    assert_equal(items[2].description, "Plugins & more.")


def test_atom() raises:
    var items = parse_feed(ATOM)
    assert_equal(len(items), 2)
    assert_equal(items[0].title, "Strings &amp; bytes")
    # The alternate link, not `replies`; `published` before `updated`.
    assert_equal(items[0].link, "https://blog.example/a")
    assert_equal(micros_to_iso(items[0].published), "2026-12-17T01:30:00Z")
    assert_equal(items[0].description, "How Mojo’s String works.")
    assert_equal(items[1].link, "https://blog.example/b")
    assert_equal(micros_to_iso(items[1].published), "2026-12-21T08:00:00Z")
    assert_equal(items[1].description, "Body here")


def test_not_a_feed() raises:
    var raised = False
    try:
        _ = parse_feed("<!doctype html><html><body>Not found</body></html>")
    except:
        raised = True
    assert_true(raised)


def test_dates() raises:
    assert_equal(micros_to_iso(rfc822_micros("Fri, 18 Dec 2026 00:00:00 GMT")), "2026-12-18T00:00:00Z")
    assert_equal(micros_to_iso(rfc822_micros("18 Dec 2026 09:30 +0100")), "2026-12-18T08:30:00Z")
    assert_equal(micros_to_iso(rfc822_micros("Mon, 21 Dec 2026 23:00:00 PST")), "2026-12-22T07:00:00Z")
    assert_equal(rfc822_micros("yesterday"), 0)
    assert_equal(micros_to_iso(iso_micros("2026-12-18")), "2026-12-18T00:00:00Z")
    assert_equal(micros_to_iso(iso_micros("2026-12-18T10:00:00+05:30")), "2026-12-18T04:30:00Z")


def test_entities_and_tags() raises:
    assert_equal(decode_entities("a &lt;b&gt; &#38; &#x41; &amp;c &bogus; & d"), "a <b> & A &c &bogus; & d")
    assert_equal(strip_tags("<p>One</p><p>two&nbsp;<em>three</em></p>\n"), "One two three")


def test_strip_blog_name() raises:
    assert_equal(strip_blog_name("Modular: MAX 26.8: Sum types", "Modular"), "MAX 26.8: Sum types")
    assert_equal(strip_blog_name("modular: lower case", "Modular"), "lower case")
    assert_equal(strip_blog_name("Modular at NeurIPS", "Modular"), "Modular at NeurIPS")
    assert_equal(strip_blog_name("Modular: ", "Modular"), "Modular: ")
    assert_equal(strip_blog_name("Threads or an event loop", "morca"), "Threads or an event loop")


def _modular() -> Feed:
    return Feed("https://www.modular.com/blog/rss.xml", "Modular", "https://www.modular.com/blog", True, 0, "seed")


def _morca() -> Feed:
    return Feed("https://morca.dev/blog/rss.xml", "morca", "https://morca.dev/blog/", True, 0, "seed")


def test_feed_posts() raises:
    var items = parse_feed(MODULAR_RSS)
    items.append(items[1].copy())  # listed twice
    items.append(Item("javascript:alert(1)", "Bad", 0, ""))
    var posts = feed_posts(_modular(), items, 5)
    assert_equal(len(posts), 3)
    assert_equal(posts[1].title, "MAX 26.8: 20 new models and Mojo 1.3: Sum types")
    assert_equal(posts[1].blog, "Modular")
    assert_equal(posts[1].first_seen, 5)


def test_merge_posts() raises:
    var old = feed_posts(_modular(), parse_feed(MODULAR_RSS), 1)
    old.append(Post("https://gone.example/a", "https://gone.example/rss", "Gone", "A", 1, "", 1, False))
    var again = feed_posts(_modular(), parse_feed(MODULAR_RSS), 9)
    again[0].title = "Renamed"
    again.append(Post("https://www.modular.com/blog/new", _modular().url, "Modular", "New", 2, "", 9, False))
    var hidden = Dict[String, Bool]()
    hidden["https://www.modular.com/blog/max-26-8"] = True
    var rows = merge_posts(old, again, [_modular(), _morca()], hidden)
    # The removed feed's post is dropped; each link once; first_seen kept.
    assert_equal(len(rows), 4)
    assert_equal(rows[0].title, "Renamed")
    assert_equal(rows[0].first_seen, 1)
    assert_true(rows[1].hidden)
    assert_false(rows[0].hidden)
    assert_equal(rows[3].first_seen, 9)


def _week() raises -> List[Post]:
    var posts = feed_posts(_modular(), parse_feed(MODULAR_RSS), 1)
    posts.append(Post(
        "https://morca.dev/blog/threads-vs-async/", _morca().url, "morca", "Threads, libcurl or an event loop",
        _day("2026-12-20T00:00:00Z"),
        "Three ways to read many small files from object storage, measured on a two-core server.", 1, False,
    ))
    # The week's edges: Monday 00:00 is in it, the next Monday isn't.
    posts.append(Post("https://www.modular.com/blog/mon", _modular().url, "Modular", "Monday", _day("2026-12-14T00:00:00Z"), "", 1, False))
    posts.append(Post("https://www.modular.com/blog/next", _modular().url, "Modular", "Next", _day("2026-12-21T00:00:00Z"), "", 1, False))
    posts.append(Post("https://other.example/x", "https://other.example/rss", "Other", "Not followed", _day("2026-12-15T00:00:00Z"), "", 1, False))
    return posts^


def test_week_filter() raises:
    var start = _day("2026-12-14T00:00:00Z") // 1_000_000
    var got = week_posts(_week(), start, [_modular(), _morca()], Dict[String, Bool]())
    assert_equal(len(got), 4)
    # By blog in the editor's order, then oldest first.
    assert_equal(got[0].title, "Monday")
    assert_equal(got[1].title, "MAX 26.8: 20 new models and Mojo 1.3: Sum types")
    assert_equal(got[2].link, "https://www.modular.com/blog/ai-signs-letter-of-intent")
    assert_equal(got[3].blog, "morca")
    # The editor's order decides which blog comes first.
    var swapped = week_posts(_week(), start, [_morca(), _modular()], Dict[String, Bool]())
    assert_equal(swapped[0].blog, "morca")


def test_hidden_left_out() raises:
    var start = _day("2026-12-14T00:00:00Z") // 1_000_000
    var hidden = Dict[String, Bool]()
    hidden["https://www.modular.com/blog/max-26-8"] = True
    hidden["https://morca.dev/blog/threads-vs-async/"] = True
    var got = week_posts(_week(), start, [_modular(), _morca()], hidden)
    assert_equal(len(got), 2)
    var md = blogs_markdown(got)
    assert_false("max-26-8" in md, md)
    assert_false("morca" in md, md)


def test_markdown() raises:
    var start = _day("2026-12-14T00:00:00Z") // 1_000_000
    var md = blogs_markdown(week_posts(_week(), start, [_modular(), _morca()], Dict[String, Bool]()))
    assert_equal(
        md,
        "## Blogs\n\n### Modular\n\n"
        "- [Monday](https://www.modular.com/blog/mon)\n"
        "- [MAX 26.8: 20 new models and Mojo 1.3: Sum types](https://www.modular.com/blog/max-26-8)\n"
        "- [ai& Signs Letter of Intent to Join Alliance Program](https://www.modular.com/blog/ai-signs-letter-of-intent)\n"
        "\n### morca\n\n"
        "- [Threads, libcurl or an event loop](https://morca.dev/blog/threads-vs-async/): Three ways to read"
        " many small files from object storage, measured on a two-core server.\n",
    )
    # No posts, no section; and the issue then ends with the ecosystem.
    assert_equal(blogs_markdown(List[Post]()), "")
    assert_equal(issue_markdown("M\n", "E\n", "", ""), "M\n\nE\n")
    var body = issue_markdown("M\n", "E\n", "S\n", md)
    assert_true(body.endswith("E\n\n" + md), body)
    var html = markdown_html(body)
    assert_true("<h2>Blogs</h2>" in html, html)
    assert_true("<h3>Modular</h3>" in html, html)
    assert_true(
        "<li><a href=\"https://www.modular.com/blog/max-26-8\">MAX 26.8: 20 new models and Mojo 1.3: Sum types</a></li>" in html,
        html,
    )


def test_markdown_is_safe() raises:
    var p = Post(
        "https://blog.example/a_(b)", "f", "A [blog]", "Use `x` and [y](z)", 1,
        "A long description that goes on " * 20, 1, False,
    )
    var md = blogs_markdown([p^])
    assert_true("### A (blog)\n" in md, md)
    assert_true("- [Use 'x' and (y)(z)](https://blog.example/a_%28b%29): A long description" in md, md)
    assert_true(md.endswith("…\n"), md)
    assert_true(cut("A long description that goes on " * 20).byte_length() <= 220)
    assert_equal(cut("short"), "short")


def test_editor_list() raises:
    var dir = String(getenv("TMPDIR", "/tmp").rstrip("/"), "/census-test-blogs-", perf_counter_ns())
    # Before the editor saves anything: the seeds, nothing hidden.
    var feeds = load_feeds(dir)
    assert_equal(len(feeds), 2)
    assert_equal(feeds[0].url, "https://www.modular.com/blog/rss.xml")
    assert_equal(feeds[1].url, "https://morca.dev/blog/rss.xml")
    assert_equal(len(load_hidden(dir)), 0)
    feeds[1].active = False
    feeds.append(Feed("https://blog.example/atom.xml", 'A "quoted" blog', "", True, 7, "marius"))
    save_feeds(dir, feeds)
    var back = load_feeds(dir)
    assert_equal(len(back), 3)
    assert_true(back[0].active)
    assert_false(back[1].active)
    assert_equal(back[2].name, 'A "quoted" blog')
    assert_equal(back[2].added_at, 7)
    assert_equal(back[2].added_by, "marius")
    # Removing every feed sticks: the seeds don't come back.
    save_feeds(dir, List[Feed]())
    assert_equal(len(load_feeds(dir)), 0)
    var hidden = Dict[String, Bool]()
    hidden["https://www.modular.com/blog/max-26-8"] = True
    save_hidden(dir, hidden)
    assert_true("https://www.modular.com/blog/max-26-8" in load_hidden(dir))
    assert_equal(len(decode_hidden(encode_hidden(Dict[String, Bool]()))), 0)
    assert_equal(len(decode_feeds(encode_feeds(seeds()))), 2)


def test_tables() raises:
    """The migration: two new tables in `digest`, made from their schemas
    as `ensure_table` makes them, and a run's rows read back as written."""
    var dir = String(getenv("TMPDIR", "/tmp").rstrip("/"), "/census-test-blogtables-", perf_counter_ns())
    var cat = FilesystemCatalog.local(dir)
    var posts_t = cat.create_table("digest", "blog_posts", Schema.parse(DIGEST_BLOG_POSTS_SCHEMA))
    var feeds_t = cat.create_table("digest", "blog_feeds", Schema.parse(DIGEST_BLOG_FEEDS_SCHEMA))
    assert_false(posts_t.metadata.has_current_snapshot)
    assert_false(feeds_t.metadata.has_current_snapshot)
    var rows = merge_posts(List[Post](), _week(), [_modular(), _morca()], Dict[String, Bool]())
    rows[0].hidden = True
    rows[0].published = 0
    var back = post_rows(posts_batch(rows))
    assert_equal(len(back), len(rows))
    assert_true(back[0].hidden)
    assert_equal(back[0].published, 0)
    assert_equal(back[3].title, rows[3].title)
    assert_equal(back[3].description, rows[3].description)
    assert_equal(back[3].published, rows[3].published)
    var checks = List[FeedCheck]()
    checks.append(FeedCheck(_modular(), 3_000_000, "ok", String(), 100, 4))
    checks.append(FeedCheck(_morca(), 3_000_000, "failed", "HTTP 404", 0, 0))
    var kb = feed_checks(feeds_batch(checks))
    assert_equal(len(kb), 2)
    assert_equal(kb[0].items, 100)
    assert_equal(kb[0].new_posts, 4)
    assert_equal(kb[1].status, "failed")
    assert_equal(kb[1].error, "HTTP 404")
    assert_equal(kb[1].feed.site, "https://morca.dev/blog/")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
