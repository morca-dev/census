"""Reads the feeds of the blogs This Week in Mojo follows and records their
posts in digest.blog_posts and each feed's state in digest.blog_feeds, for
the issue's Blogs section. Daily partitions from 2026-12-21, each run at
04:00 Pacific for that day (`fire=Current`), so Monday's run is in before
weekly_digest's at 04:30; a run by hand (`morca backfill blog_feeds
<today>`) reads the feeds again at once, after a feed is added at
/editor/blogs.

The feeds are the editor's list (`blog_list`, edited in the console at
/editor/blogs; Modular's blog and morca's until it is first changed). Each
feed that isn't paused is fetched once (`fetch.get_page`) and read as RSS
2.0 or Atom (`blogs.parse_feed`); a post is stored once per link, its
title without the blog's name in front, its description as text, and
keeps the time a run first saw it. A feed that fails (an HTTP error such
as a 404, a timeout, a body that is no feed) is logged and recorded as
`failed` in digest.blog_feeds, its posts kept, and the run goes on: only a
table that can't be written fails it. Both tables are rewritten whole each
run (`replace.replace_files`), a few hundred rows; the posts of a feed
removed from the list are dropped, and each post's `hidden` is the
editor's choice as the run found it.

    ./build/blog_feeds run --partitions 2026-12-21
"""

from std.os import getenv, setenv

from morca import Cron, Ctx, Current, Daily, Day, Mapped, Pipeline, Step, morca_main
from morca.civil import now
from morca.tables import Table, ensure_table, scan

from blog_list import load_feeds, load_hidden
from blogs import FeedCheck, Post, feed_posts, feeds_batch, merge_posts, parse_feed, post_rows, posts_batch
from fetch import get_page
from lake import DIGEST_BLOG_FEEDS, DIGEST_BLOG_POSTS, digest_blog_feeds_schema, digest_blog_posts_schema
from replace import replace_files
from spotlight_queue import queue_root


def _files(mut ctx: Ctx, t: Table) raises -> Tuple[List[String], Int64]:
    """The table's data files and the rows they hold."""
    var files = List[String]()
    var rows = Int64(0)
    if t.metadata.has_current_snapshot:
        for task in scan(ctx, t).plan_files():
            files.append(task.data_file.file_path)
            rows += task.data_file.record_count
    return (files^, rows)


def fetch(mut ctx: Ctx, d: Day) raises -> Int:
    """Reads each active feed, merges its posts into digest.blog_posts and
    records each feed's state in digest.blog_feeds. Returns the new posts."""
    var root = queue_root()
    var feeds = load_feeds(root)
    var hidden = load_hidden(root)
    ctx.log(String(len(feeds), " feeds and ", len(hidden), " hidden posts in the editor's list (", root, "/blogs)"))
    var tp = ensure_table(ctx, DIGEST_BLOG_POSTS, digest_blog_posts_schema())
    var tf = ensure_table(ctx, DIGEST_BLOG_FEEDS, digest_blog_feeds_schema())

    # The current rows, and the files they are in: the commit below removes
    # every file, so the rows read must add up to what the files hold.
    var old = List[Post]()
    var pf = _files(ctx, tp)
    if tp.metadata.has_current_snapshot:
        for b in scan(ctx, tp).to_batches():
            for ref p in post_rows(b):
                old.append(p.copy())
    if Int64(len(old)) != pf[1]:
        raise Error(DIGEST_BLOG_POSTS, ": read ", len(old), " rows but its files hold ", pf[1])
    var known = Dict[String, Bool]()
    for ref p in old:
        known[p.link] = True

    var at = now() * 1_000_000
    var fetched = List[Post]()
    var checks = List[FeedCheck]()
    var failed = 0
    var added = 0
    for ref f in feeds:
        if not f.active:
            ctx.log(String(f.name, " (", f.url, "): paused, not read"))
            checks.append(FeedCheck(f.copy(), at, "paused", String(), 0, 0))
            continue
        var error = String()
        var items = 0
        var new = 0
        try:
            var r = get_page(f.url)
            if r.status != 200:
                error = String("HTTP ", r.status)
            else:
                var parsed = parse_feed(r.body)
                items = len(parsed)
                for ref p in feed_posts(f, parsed, at):
                    if p.link not in known:
                        new += 1
                        known[p.link] = True
                    fetched.append(p.copy())
        except e:
            error = String(e)
        if error:
            failed += 1
            ctx.log(String(f.name, " (", f.url, "): failed, its posts kept: ", error))
            checks.append(FeedCheck(f.copy(), at, "failed", error, 0, 0))
        else:
            added += new
            ctx.log(String(f.name, " (", f.url, "): ", items, " items, ", new, " new posts"))
            checks.append(FeedCheck(f.copy(), at, "ok", String(), items, new))

    var rows = merge_posts(old, fetched, feeds, hidden)
    var hid = 0
    for ref p in rows:
        if p.hidden:
            hid += 1
    var id = replace_files(ctx, tp, pf[0], [posts_batch(rows)])
    ctx.log(String(
        DIGEST_BLOG_POSTS, " ", len(old), " -> ", len(rows), " rows (", added, " new, ", hid,
        " hidden); snapshot ", id,
    ))
    var ff = _files(ctx, tf)
    var fid = replace_files(ctx, tf, ff[0], [feeds_batch(checks)])
    ctx.log(String(
        DIGEST_BLOG_FEEDS, ": ", len(checks), " feeds, ", failed, " failed; snapshot ", fid,
    ))
    return added


# `Mapped`: once per partition, a `Day`. No dista task: a few requests,
# one after another. replaces=: each run rewrites both tables
# (replace.replace_files), so `morca backfill --rerun` needs no
# --allow-append.
comptime Fetch = Step[
    "fetch",
    Day,
    Int,
    fetch,
    Mapped,
    retries=1,
    reads=[DIGEST_BLOG_POSTS, DIGEST_BLOG_FEEDS],
    replaces=[DIGEST_BLOG_POSTS, DIGEST_BLOG_FEEDS],
]
# Daily at 04:00 Pacific, half an hour before weekly_digest on Mondays. A
# run reads the feeds as they are now, so a missed day needs no catch-up.
comptime BlogFeeds = Pipeline[
    "blog_feeds",
    Fetch,
    partitions=Daily["2026-12-21"],
    schedule=Cron["0 4 * * *", "America/Los_Angeles"],
    fire=Current,
    catchup=False,
]


def main() raises:
    if not getenv("MORCA_WAREHOUSE"):
        _ = setenv("MORCA_WAREHOUSE", "build/warehouse")
    morca_main[BlogFeeds]()
