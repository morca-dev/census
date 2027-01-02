"""This Week in Mojo as published: the ecosystem section's Markdown
(`ecosystem.ecosystem_markdown`), the issue's title and body
(`issue`), and the HTML made from the Markdown (`issue.markdown_html`)."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from ecosystem import EcoFact, StarCount, ecosystem_markdown, week_gains
from issue import inline_html, issue_markdown, issue_title, markdown_html


def _f(kind: String, rank: Int, repo: String, value: Int64, total: Int64, text: String, detail: String = "") -> EcoFact:
    var url = String()
    if kind == "release":
        url = String("https://github.com/", repo, "/releases/tag/", text)
    elif repo:
        url = String("https://mojourney.dev/repos/", repo)
    return EcoFact(kind, rank, repo, value, total, text, detail, url)


def _facts() -> List[EcoFact]:
    return [
        # Written out of rank order: the section sorts them.
        _f("new", 1, "bob/json", 3, 3, ""),
        _f("new", 0, "acme/toml", 12, 12, "A TOML reader"),
        _f("rising", 0, "acme/http", 40, 512, "HTTP for Mojo"),
        _f("rising", 1, "carol/one", 1, 9, ""),
        _f("release", 0, "acme/http", 512, 0, "v1.2.0", "Faster parsing"),
        _f("release", 1, "bob/json", 3, 1, "v0.1.0-rc1"),
        # An issue's facts from before the Forge section: not shown.
        _f("version", 0, "", 7, 0, "26.1"),
        _f("total", 0, "", 3, 0, "new"),
        _f("total", 1, "", 25, 0, "active"),
        _f("total", 2, "", 1, 0, "stars"),
    ]


def test_ecosystem_markdown() raises:
    var md = ecosystem_markdown(_facts())
    assert_true(md.startswith("## Around the ecosystem\n\n"))
    assert_true(
        "3 new Mojo libraries this week, 25 repos with commits and 1 new star." in md, md
    )
    assert_true(
        "- [acme/toml](https://mojourney.dev/repos/acme/toml): A TOML reader\n"
        "- [bob/json](https://mojourney.dev/repos/bob/json)\n"
        "- And 1 more on [Mojourney](https://mojourney.dev/repos).\n" in md,
        md,
    )
    assert_true(
        "- [acme/http](https://mojourney.dev/repos/acme/http) gained 40 stars, to 512: HTTP for Mojo\n"
        "- [carol/one](https://mojourney.dev/repos/carol/one) gained 1 star, to 9\n" in md,
        md,
    )
    assert_true(
        "- [acme/http](https://mojourney.dev/repos/acme/http)"
        " [v1.2.0](https://github.com/acme/http/releases/tag/v1.2.0): Faster parsing\n" in md,
        md,
    )
    assert_true("[v0.1.0-rc1](https://github.com/bob/json/releases/tag/v0.1.0-rc1) (pre-release)\n" in md, md)
    assert_false("- And " in md[byte = md.find("### Releases").or_else(0) :], md)
    assert_false("26.1" in md, md)
    assert_false("Forge" in md, md)


def _package(kind: String, rank: Int, repo: String, package: String, version: String) -> EcoFact:
    return EcoFact(kind, rank, repo, 0, 0, package, version, String("https://prefix.dev/p/", package))


def test_forge_section() raises:
    var facts = _facts()
    facts.append(_package("forge_new", 1, "", "loose", "0.1"))
    facts.append(_package("forge_new", 0, "acme/http", "acme-http", "1.2.0"))
    facts.append(_package("forge_updated", 0, "acme/toml", "toml", "2.0"))
    facts.append(_package("forge_updated", 1, "acme/toml", "toml-cli", "2.1"))
    facts.append(_f("total", 3, "", 56, 0, "forge"))
    facts.append(_f("total", 4, "", 5, 0, "forge_new"))
    facts.append(_f("total", 5, "", 2, 0, "forge_updated"))
    var md = ecosystem_markdown(facts)
    assert_true(
        md.endswith(
            "### Forge\n\n[mojo-forge](https://prefix.dev/channels/mojo-forge), the community channel for"
            " Mojo packages, has 56 packages: 5 new this week and 2 updated.\n\n"
            "- [acme-http](https://prefix.dev/p/acme-http) 1.2.0, from [acme/http](https://github.com/acme/http)\n"
            "- [loose](https://prefix.dev/p/loose) 0.1\n"
            "- And 3 more on [mojo-forge](https://prefix.dev/channels/mojo-forge).\n\n"
            "Updated: [toml](https://prefix.dev/p/toml) 2.0, [toml-cli](https://prefix.dev/p/toml-cli) 2.1.\n\n"
        ),
        md,
    )


def test_ecosystem_quiet_week() raises:
    var facts: List[EcoFact] = [
        _f("total", 0, "", 0, 0, "new"),
        _f("total", 1, "", 1, 0, "active"),
        _f("total", 2, "", 0, 0, "stars"),
    ]
    var md = ecosystem_markdown(facts)
    assert_true("0 new Mojo libraries this week, 1 repo with commits and 0 new stars." in md, md)
    assert_false("###" in md, md)


def test_ecosystem_without_stars() raises:
    """No star counts for the week: nothing said of stars, not zero."""
    var facts = List[EcoFact]()
    for ref f in _facts():
        if f.text != "stars" and f.kind != "rising":
            facts.append(f.copy())
    var md = ecosystem_markdown(facts)
    assert_true("public GitHub repos: 3 new Mojo libraries this week and 25 repos with commits.\n" in md, md)
    assert_false("star" in md, md)
    assert_true("### New libraries" in md, md)
    assert_true("### Releases" in md, md)


def test_week_gains() raises:
    var mon = 20_794  # a Monday
    var counts: List[StarCount] = [
        # Out of order; the week's first and last counts are what matters.
        StarCount("a/steady", mon + 7, 112), StarCount("a/steady", mon, 100),
        StarCount("a/steady", mon - 1, 90), StarCount("a/steady", mon + 3, 130),
        StarCount("a/steady", mon + 8, 500),  # next week's
        StarCount("a/lost", mon, 10), StarCount("a/lost", mon + 7, 8),
        StarCount("a/same", mon, 10), StarCount("a/same", mon + 7, 10),
        StarCount("a/created", mon + 2, 3), StarCount("a/created", mon + 7, 5),
        StarCount("a/found", mon + 2, 40), StarCount("a/found", mon + 7, 41),
        StarCount("a/gone", mon, 7),
        StarCount("a/monday-missed", mon - 2, 1), StarCount("a/monday-missed", mon + 6, 4),
        StarCount("a/too-old", mon - 4, 1), StarCount("a/too-old", mon + 7, 9),
    ]
    var created: Dict[String, Int] = {"a/created": mon + 1, "a/found": 18_000}
    var g = week_gains(counts, created, mon).value().copy()
    assert_equal(g["a/steady"], 12)
    assert_equal(g["a/created"], 5)  # it started the week with none
    assert_equal(g["a/found"], 1)  # its earlier stars aren't the week's
    assert_equal(g["a/monday-missed"], 3)
    for none in ["a/lost", "a/same", "a/gone", "a/too-old"]:
        assert_false(String(none) in g, String(none))
    assert_equal(len(g), 4)


def test_week_gains_needs_the_whole_week() raises:
    var mon = 20_794
    var none = Dict[String, Int]()
    assert_false(Bool(week_gains(List[StarCount](), none, mon)))
    # mojo_stats stopped on Wednesday.
    assert_false(Bool(week_gains([StarCount("a/b", mon, 1), StarCount("a/b", mon + 2, 9)], none, mon)))
    # No count from before the week.
    assert_false(Bool(week_gains([StarCount("a/b", mon + 1, 1), StarCount("a/b", mon + 7, 9)], none, mon)))
    # Sunday's will do when the next Monday's isn't there.
    # Unless the week is under way.
    assert_equal(
        week_gains([StarCount("a/b", mon, 1), StarCount("a/b", mon + 2, 9)], none, mon, True).value()["a/b"], 8
    )
    assert_equal(week_gains([StarCount("a/b", mon, 1), StarCount("a/b", mon + 6, 9)], none, mon).value()["a/b"], 8)


def test_issue_title() raises:
    # 2026-11-30 is a Monday: 20_787 days after 1970-01-01.
    assert_equal(issue_title(20_787 * 86400), "This Week in Mojo: Nov 30 to Dec 6, 2026")
    # Across a year: 2026-12-28 to 2027-01-03.
    assert_equal(
        issue_title(20_815 * 86400), "This Week in Mojo: Dec 28, 2026 to Jan 3, 2027"
    )


def test_issue_markdown() raises:
    assert_equal(issue_markdown("intro\n\n## Mojo\n\n", "## Around\n"), "intro\n\n## Mojo\n\n## Around\n")


def test_inline_html() raises:
    assert_equal(inline_html("a <b> & `x<y>`"), "a &lt;b&gt; &amp; <code>x&lt;y&gt;</code>")
    assert_equal(
        inline_html("[`List`](https://e.com/a?b=1&c=2) moved"),
        "<a href=\"https://e.com/a?b=1&amp;c=2\"><code>List</code></a> moved",
    )
    # Unclosed marks are text.
    assert_equal(inline_html("a [b and `c"), "a [b and `c")
    assert_equal(inline_html("[x](y"), "[x](y")


def test_emphasis() raises:
    assert_equal(inline_html("a **bold *and* `x*y`** b"), "a <strong>bold <em>and</em> <code>x*y</code></strong> b")
    assert_equal(inline_html("*[t](https://a.b)*, (*so*)"), '<em><a href="https://a.b">t</a></em>, (<em>so</em>)')
    # What isn't emphasis stays as written.
    for s in ["2 * 3 * 4", "a*b*c", "*args and **kwargs", "**open", "*", "**", "***", "*a*x"]:
        assert_equal(inline_html(String(s)), String(s))


def test_markdown_html() raises:
    var md = String(
        "Intro line one\nand two.\n\n",
        "## Mojo\n\n",
        "- First ([a1](https://x/1))\n",
        "- Second\n\n",
        "### Sub\n",
        "Text after.\n",
    )
    assert_equal(
        markdown_html(md),
        String(
            "<p>Intro line one and two.</p>\n",
            "<h2>Mojo</h2>\n",
            "<ul>\n<li>First (<a href=\"https://x/1\">a1</a>)</li>\n<li>Second</li>\n</ul>\n",
            "<h3>Sub</h3>\n",
            "<p>Text after.</p>\n",
        ),
    )
    # A list running to the end is closed.
    assert_equal(markdown_html("- a\n- b"), "<ul>\n<li>a</li>\n<li>b</li>\n</ul>\n")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
