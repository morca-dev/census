"""The sections of This Week in Mojo as they were generated, in
`digest.sections`: what each placeholder of the editor's text
(`issue_text`) stood for at the time of a run.

Two pipelines write them. weekly_preview does each night, for the week
under way (`PREVIEW`), so the editor sees the week's sections as they
stand. weekly_digest does on Monday, for the issue it publishes (`ISSUE`);
weekly_publish puts those same sections around a text edited since, with
no model and nothing counted again.
"""

from morca import Ctx
from morca.tables import BatchBuilder, scan, table
from parquet import RecordBatch

from blog_list import load_feeds, load_hidden
from blogs import Feed, Post, blogs_markdown, post_rows, week_posts
from cols import col, i64_at, str_at
from draft import Draft, max_section, mojo_section, nightlies_section
from ecosystem import EcoFact, census_section, forge_section
from lake import DIGEST_BLOG_POSTS, exists, try_load
from spotlight_queue import queue_root
from weekdigest import Fact

comptime PREVIEW = "preview"
comptime ISSUE = "issue"


@fieldwise_init
struct Sections(Copyable, Movable):
    """The sections one run made for a week."""

    var at: Int64
    """When, in microseconds since the epoch."""
    var source: String
    """`PREVIEW` or `ISSUE`."""
    var by_name: Dict[String, String]
    """Markdown by placeholder; empty for a section with nothing to say. A
    placeholder that isn't here wasn't made (a preview has a spotlight only
    from the queue)."""


def generated(draft: Draft, facts: List[Fact], eco: List[EcoFact], blogs: String) raises -> Dict[String, String]:
    """Every section but the spotlight and the forum's."""
    var out = Dict[String, String]()
    out["intro"] = draft.intro
    out["mojo"] = mojo_section(draft, facts)
    out["max"] = max_section(draft, facts)
    out["nightlies"] = nightlies_section(facts)
    out["ecosystem"] = census_section(eco)
    out["forge"] = forge_section(eco)
    out["blogs"] = blogs
    return out^


def add_sections(mut b: BatchBuilder, week: String, s: Sections) raises:
    """A row of `digest.sections` for each section."""
    var c = b.roots.copy()
    for e in s.by_name.items():
        b.add_str(c[0], week)
        b.add_int(c[1], s.at)
        b.add_str(c[2], s.source)
        b.add_str(c[3], e.key)
        b.add_str(c[4], e.value)


def take_sections(mut best: Optional[Sections], b: RecordBatch, week: String) raises:
    """Keeps in `best` the sections to use for `week`, of it and `b`'s
    rows: the published issue's before any preview, then the newest. A
    run's rows have one time."""
    var iw = col(b, "week")
    var iat = col(b, "created_at")
    var isrc = col(b, "source")
    var iname = col(b, "name")
    var imd = col(b, "markdown")
    for r in range(b.num_rows):
        if str_at(b.column(iw), r) != week:
            continue
        var at = i64_at(b.column(iat), r)
        var source = str_at(b.column(isrc), r)
        if best:
            ref have = best.value()
            var mine = have.source == ISSUE
            var theirs = source == ISSUE
            if (mine and not theirs) or (mine == theirs and have.at > at):
                continue
            if mine == theirs and have.at == at:
                best.value().by_name[str_at(b.column(iname), r)] = str_at(b.column(imd), r)
                continue
        var by_name = Dict[String, String]()
        by_name[str_at(b.column(iname), r)] = str_at(b.column(imd), r)
        best = Sections(at, source, by_name^)


def read_sections(week: String) raises -> Optional[Sections]:
    """The sections to use for `week` (`take_sections`), for the console."""
    var best: Optional[Sections] = None
    var t = try_load("digest", "sections")
    if t and t.value().metadata.has_current_snapshot:
        for b in t.value().scan().to_batches():
            take_sections(best, b, week)
    return best^


# ── the Blogs section ────────────────────────────────────────────────────────


@fieldwise_init
struct Blogs(Movable):
    """What the Blogs section is made from: every post, the editor's
    feeds and hidden posts."""

    var posts: List[Post]
    var feeds: List[Feed]
    var hidden: Dict[String, Bool]

    def markdown(self, start: Int64) -> String:
        """The week's section, "" when it has no posts."""
        return blogs_markdown(week_posts(self.posts, start, self.feeds, self.hidden))


def read_blogs(mut ctx: Ctx) raises -> Blogs:
    """The posts of `digest.blog_posts` and the editor's list. Without the
    table (blog_feeds hasn't run) there are none; without the editor's
    files, the table's own `hidden` flags count."""
    var posts = List[Post]()
    if exists("digest", "blog_posts"):
        var t = table(ctx, DIGEST_BLOG_POSTS)
        if t.metadata.has_current_snapshot:
            for b in scan(ctx, t).to_batches():
                for ref p in post_rows(b):
                    posts.append(p.copy())
    var root = queue_root()
    var feeds: List[Feed]
    var hidden: Dict[String, Bool]
    try:
        feeds = load_feeds(root)
        hidden = load_hidden(root)
    except e:
        ctx.log(String("the editor's blog list (", root, "/blogs) didn't read, so the table's is used: ", e))
        var seen = Dict[String, Bool]()
        feeds = List[Feed]()
        hidden = Dict[String, Bool]()
        for ref p in posts:
            if p.hidden:
                hidden[p.link] = True
            if p.feed not in seen:
                seen[p.feed] = True
                feeds.append(Feed(p.feed, p.blog, String(), True, 0, String()))
    ctx.log(String(len(posts), " blog posts, ", len(feeds), " feeds, ", len(hidden), " hidden"))
    return Blogs(posts^, feeds^, hidden^)
