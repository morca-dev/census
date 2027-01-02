"""The editor's text of an issue (`issue_text`): filling its placeholders,
what the editor is warned about, its summary, its file and its week."""

from std.os import getenv
from std.subprocess import run
from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true
from std.time import perf_counter_ns

from issue import issue_markdown
from issue_text import (
    IssueText,
    default_text,
    fill,
    left_out,
    load_text,
    make_mine,
    placeholder_of,
    problems,
    remove_text,
    save_text,
    summary_of,
    text_path,
    valid_week,
    week_at,
    week_start,
)
from morca import Week


def _sections() -> Dict[String, String]:
    var s = Dict[String, String]()
    s["intro"] = "The intro."
    s["mojo"] = "## Mojo\n\n- One\n\n"
    s["max"] = "## MAX\n\n- Two\n\n"
    s["nightlies"] = "## Nightlies and releases\n\nNone.\n"
    s["spotlight"] = "## Spotlight: a/b\n\nText.\n"
    s["ecosystem"] = "## Around the ecosystem\n\nTotals.\n\n"
    s["forge"] = "### Forge\n\nPackages.\n\n"
    s["blogs"] = "## Blogs\n\n- A post\n"
    return s^


def test_default_is_the_usual_issue() raises:
    """Without an editor's text the issue is what it was before there could
    be one."""
    var s = _sections()
    var modular = String(s["intro"], "\n\n", s["mojo"], s["max"], s["nightlies"])
    var ecosystem = String(s["ecosystem"], s["forge"])
    assert_equal(fill(default_text(), s), issue_markdown(modular, ecosystem, s["spotlight"], s["blogs"]))
    # A week without a spotlight or posts.
    s["spotlight"] = ""
    s["blogs"] = ""
    assert_equal(fill(default_text(), s), issue_markdown(modular, ecosystem))
    assert_equal(len(problems(default_text())), 0)
    assert_equal(len(left_out(default_text())), 0)


def test_fill_around_the_editors_words() raises:
    var body = (
        "My own intro,\non two lines.\n\n{{forge}}\nRight under it.\n\n\n  {{ Mojo }}  \n"
        "{{nothing}}\n{{blogs}}\n\n## Mine\n\n- {{mojo}} in a line\n"
    )
    var s = _sections()
    s["blogs"] = ""
    assert_equal(
        fill(body, s),
        "My own intro,\non two lines.\n\n## Forge\n\nPackages.\n\nRight under it.\n\n"
        "## Mojo\n\n- One\n\n## Mine\n\n- {{mojo}} in a line\n",
    )
    # A section's text isn't looked at for placeholders.
    s["mojo"] = "- a\n{{max}}"
    assert_equal(fill("{{mojo}}", s), "- a\n{{max}}\n")


def test_make_mine() raises:
    var text = "Hi.\n\n{{mojo}}\n\n{{ecosystem}}\n\n{{forge}}\n"
    # In place of its line, the rest as it was.
    assert_equal(
        make_mine(text, "mojo", "## Mojo\n\n- a\n"),
        "Hi.\n\n## Mojo\n\n- a\n\n{{ecosystem}}\n\n{{forge}}\n",
    )
    # Forge's heading as `fill` has it: a part of the census's right after it.
    assert_equal(
        make_mine(text, "forge", "### Forge\n\nx\n"),
        "Hi.\n\n{{mojo}}\n\n{{ecosystem}}\n\n### Forge\n\nx\n",
    )
    assert_equal(make_mine("{{forge}}\ntail", "forge", "### Forge\n\nx"), "## Forge\n\nx\n\ntail\n")
    # What it publishes is what the placeholder would have.
    var s = Dict[String, String]()
    s["mojo"] = "## Mojo\n\n- a\n"
    s["ecosystem"] = "## Census\n\ny\n"
    s["forge"] = "### Forge\n\nx\n"
    for name in ["mojo", "ecosystem", "forge"]:
        if name != "ecosystem":
            assert_equal(fill(make_mine(text, name, s[name]), s), fill(text, s))
    # Nothing to take, or nowhere to put it.
    assert_equal(make_mine(text, "mojo", "\n"), text)
    assert_equal(make_mine("Hi.\n", "mojo", "x"), "Hi.\n")


def test_problems() raises:
    assert_equal(placeholder_of(" {{Mojo}} "), "mojo")
    assert_equal(placeholder_of("{{a}} {{b}}"), "")
    assert_equal(placeholder_of("{{}}"), "")
    var got = problems("{{mojo}}\n{{mojo}}\n{{max}} now\n{{typo}}\nplain")
    assert_equal(len(got), 3)
    assert_true("twice" in got[0])
    assert_true("line of its own: {{max}} now" in got[1])
    assert_true("{{typo}}" in got[2])
    assert_equal(left_out("{{intro}}\n{{mojo}}\n{{max}}\n{{nightlies}}\n{{ecosystem}}\n{{blogs}}"), ["spotlight", "forge", "forum"])


def test_summary() raises:
    assert_equal(
        summary_of("# T\n\n- a\n\nSee [the **docs**](https://a.b/c), and\n`x`.\n\nMore.", "f"),
        "See the docs, and x.",
    )
    assert_equal(
        summary_of("*Mojo* 1.4 & [`Span`](https://a.b/c): `a*b*c`, 2 * 3, **a *new* one**, `open.", "f"),
        "Mojo 1.4 & Span: a*b*c, 2 * 3, a new one, `open.",
    )
    assert_equal(summary_of("## Only\n\n- bullets\n", "f"), "f")


def test_files() raises:
    var root = String(getenv("TMPDIR", "/tmp").rstrip("/"), "/census-test-issue-text-", perf_counter_ns())
    assert_false(load_text(root, "2026-W53"))
    save_text(root, IssueText("2026-W53", 'Hi "you"\n\n{{mojo}} é\n', 1_800_000_000, "ed"))
    var t = load_text(root, "2026-W53").value().copy()
    assert_equal(t.text, 'Hi "you"\n\n{{mojo}} é\n')
    assert_equal(t.saved_at, 1_800_000_000)
    assert_equal(t.saved_by, "ed")
    # One that doesn't read is an error, not a week without a text.
    with open(text_path(root, "2026-W52"), "w") as f:
        f.write("{}")
    with assert_raises():
        _ = load_text(root, "2026-W52")
    remove_text(root, "2026-W53")
    assert_false(load_text(root, "2026-W53"))
    with assert_raises():
        _ = text_path(root, "../x")
    _ = run(String("rm -rf '", root, "'"))


def test_weeks() raises:
    assert_true(valid_week("2026-W53"))
    assert_false(valid_week("2027-W53") or valid_week("2026-W5") or valid_week("x"))
    # 2026-12-28 00:00 UTC, a Monday, and the second before it.
    assert_equal(week_start(Week.parse("2026-W53")), 1_798_416_000)
    assert_equal(String(week_at(1_798_416_000)), "2026-W53")
    assert_equal(String(week_at(1_798_415_999)), "2026-W52")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
